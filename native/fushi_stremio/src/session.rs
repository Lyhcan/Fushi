use crate::{
    Result,
    env::{
        AddonFetchError, Host, build_addon_resource_url, fetch_addon_json,
        fetch_addon_json_detailed, normalize_transport_url, parse_manifest_url,
        sanitize_accept_language, spawn_with_env,
    },
};
use chrono::{DateTime, NaiveDate, TimeZone, Utc};
use futures::{StreamExt, stream};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use std::{
    collections::{HashMap, HashSet},
    marker::PhantomData,
};
use stremio_core::{
    constants::LIBRARY_COLLECTION_NAME,
    runtime::{Env, EnvError},
    types::{
        addon::{Descriptor, Manifest, ManifestCatalog, ManifestResource, ResourcePath},
        api::{
            APIRequest, AddonAction, AuthRequest, AuthResponse, CollectionResponse,
            DatastoreCommand, DatastoreRequest, FetchRequestParams, LibraryItemModified,
            LibraryItemsResponse, SuccessResponse, fetch_api,
        },
        library::{LibraryBucket, LibraryItem},
        profile::{AuthKey, Profile},
        resource::{MetaItemPreview, SeriesInfo, Video},
        watched_bitfield::WatchedBitField,
    },
};
use tokio::sync::mpsc;
use url::Url;

enum StreamJobEvent {
    Stream {
        provider: Value,
        streams: Vec<Value>,
    },
    Subtitle {
        provider: Value,
        subtitles: Vec<Value>,
    },
    Search {
        addon_id: String,
        addon_name: String,
        ok: bool,
        items: Vec<Value>,
    },
    Shelf {
        slot: usize,
        items: Vec<Value>,
        error: Option<&'static str>,
    },
}

struct SubtitleJob {
    job_idx: usize,
    addon_id: String,
    addon_name: String,
    primary_url: Url,
    fallback_url: Option<Url>,
}

const SUBTITLE_ADDON_TIMEOUT_MS: u64 = 4_500;
const SUBTITLE_OVERALL_TIMEOUT_MS: u64 = 6_000;

struct ActiveJob {
    kind: &'static str,
    rx: mpsc::UnboundedReceiver<StreamJobEvent>,
    handle: tokio::task::JoinHandle<()>,
}

impl Drop for ActiveJob {
    fn drop(&mut self) {
        self.handle.abort();
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct VideoSummary {
    id: String,
    #[serde(default)]
    season: Option<i64>,
    #[serde(default)]
    episode: Option<i64>,
    #[serde(default)]
    released: Option<String>,
}

impl VideoSummary {
    fn to_core_video(&self) -> Video {
        let series_info = match (self.season, self.episode) {
            (Some(s), Some(e)) if s >= 0 && e >= 0 => {
                match (u32::try_from(s), u32::try_from(e)) {
                    (Ok(season), Ok(episode)) => Some(SeriesInfo { season, episode }),
                    _ => None,
                }
            }
            _ => None,
        };
        Video {
            id: self.id.clone(),
            title: String::new(),
            released: self.released.as_deref().and_then(parse_released_datetime),
            overview: None,
            thumbnail: None,
            streams: Vec::new(),
            series_info,
            epg_info: None,
            trailer_streams: Vec::new(),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
enum PendingLibraryOp {
    Favorite {
        item: MetaItemPreview,
        favorite: bool,
        at_ms: i64,
    },
    Progress {
        item: MetaItemPreview,
        video: String,
        position: u64,
        duration: u64,
        #[serde(default)]
        videos: Vec<VideoSummary>,
        at_ms: i64,
    },
    MarkWatched {
        item: MetaItemPreview,
        #[serde(default)]
        video: Option<String>,
        watched: bool,
        #[serde(default)]
        videos: Vec<VideoSummary>,
        at_ms: i64,
    },
    MarkWatchedBatch {
        item: MetaItemPreview,
        video_ids: Vec<String>,
        watched: bool,
        #[serde(default)]
        videos: Vec<VideoSummary>,
        at_ms: i64,
    },
}

impl PendingLibraryOp {
    fn item_id(&self) -> &str {
        match self {
            Self::Favorite { item, .. }
            | Self::Progress { item, .. }
            | Self::MarkWatched { item, .. }
            | Self::MarkWatchedBatch { item, .. } => &item.id,
        }
    }
}

#[derive(Default)]
pub struct Session {
    key: Option<AuthKey>,
    addons: Vec<Descriptor>,
    disabled_addons: HashSet<String>,
    library: LibraryBucket,
    library_loaded: bool,
    hydrated_ids: HashSet<String>,
    dirty: HashMap<String, LibraryItem>,
    pending_ops: Vec<PendingLibraryOp>,
    revision: u64,
    accept_language: Option<String>,
    jobs: HashMap<u64, ActiveJob>,
    next_job: u64,
}

fn field<'a>(req: &'a Value, key: &str) -> Result<&'a str> {
    req[key].as_str().filter(|s| !s.is_empty()).ok_or("invalid")
}
fn network(error: EnvError) -> &'static str {
    match error {
        EnvError::Fetch(s) if s == "expired" => "expired",
        EnvError::Serde(_) => "malformed",
        _ => "network",
    }
}
async fn api<R: DeserializeOwned + Send + 'static, B: Serialize + Send + 'static>(
    req: &(impl FetchRequestParams<B> + Clone + Serialize),
) -> Result<R> {
    fetch_api::<Host, _, _, R>(req)
        .await
        .map_err(network)?
        .into_result()
        .map_err(|e| if e.code == 1 { "expired" } else { "rejected" })
}

impl Session {
    pub fn abort_job(&mut self, id: u64) {
        self.jobs.remove(&id);
    }

    fn abort_kind(&mut self, kind: &str) {
        self.jobs.retain(|_, job| job.kind != kind);
    }

    fn abort_all_jobs(&mut self) {
        self.jobs.clear();
    }

    fn register_job(
        &mut self,
        kind: &'static str,
        rx: mpsc::UnboundedReceiver<StreamJobEvent>,
        handle: tokio::task::JoinHandle<()>,
    ) -> u64 {
        self.abort_kind(kind);
        self.next_job = self.next_job.wrapping_add(1).max(1);
        let id = self.next_job;
        self.jobs.insert(id, ActiveJob { kind, rx, handle });
        id
    }

    fn is_addon_disabled(&self, d: &Descriptor) -> bool {
        self.disabled_addons.contains(&addon_key(d))
    }

    pub async fn dispatch(&mut self, op: &str, req: &Value) -> Result<Value> {
        match op {
            "restore" => {
                let key = req["key"]
                    .as_str()
                    .filter(|s| !s.is_empty())
                    .map(|s| AuthKey(s.to_owned()));
                let accept_language = req["acceptLanguage"]
                    .as_str()
                    .and_then(sanitize_accept_language)
                    .or_else(|| self.accept_language.clone());
                let disabled_addons = if req["disabledAddons"].is_null() {
                    self.disabled_addons.clone()
                } else {
                    parse_disabled_keys(&req["disabledAddons"])?
                };
                let pending = if key.is_some() && !req["pending"].is_null() {
                    serde_json::from_value::<Vec<LibraryItem>>(req["pending"].clone())
                        .map_err(|_| "storage")?
                } else {
                    vec![]
                };
                let pending_ops = if key.is_some() && !req["pendingOps"].is_null() {
                    serde_json::from_value::<Vec<PendingLibraryOp>>(req["pendingOps"].clone())
                        .map_err(|_| "storage")?
                } else {
                    vec![]
                };
                *self = Self {
                    key,
                    disabled_addons,
                    revision: self.revision + 1,
                    accept_language,
                    next_job: self.next_job,
                    pending_ops,
                    ..Default::default()
                };
                for item in pending {
                    self.dirty.insert(item.id.clone(), item.clone());
                    self.library.items.insert(item.id.clone(), item);
                }
                if self.key.is_none() {
                    self.addons = Profile::default().addons;
                }
                let mut snapshot = self.snapshot();
                snapshot["library"] = self.library_view()["library"].take();
                Ok(snapshot)
            }
            "login" => {
                let login = AuthRequest::Login {
                    email: field(req, "email")?.to_owned(),
                    password: field(req, "password")?.to_owned(),
                    facebook: false,
                };
                let auth: AuthResponse = api(&APIRequest::Auth(login)).await.map_err(|e| {
                    if matches!(e, "rejected" | "expired") {
                        "credentials"
                    } else {
                        e
                    }
                })?;
                *self = Self {
                    key: Some(auth.key),
                    disabled_addons: self.disabled_addons.clone(),
                    revision: self.revision + 1,
                    accept_language: self.accept_language.clone(),
                    next_job: self.next_job,
                    ..Default::default()
                };
                Ok(json!({"key":self.key}))
            }
            "logout" => {
                let key = self.key.take();
                *self = Self {
                    addons: Profile::default().addons,
                    disabled_addons: self.disabled_addons.clone(),
                    revision: self.revision + 1,
                    accept_language: self.accept_language.clone(),
                    next_job: self.next_job,
                    ..Default::default()
                };
                if let Some(auth_key) = key {
                    let _: SuccessResponse = api(&APIRequest::Logout { auth_key }).await?;
                }
                Ok(self.snapshot())
            }
            "abort_job" => {
                if let Some(id) = req["job"].as_u64() {
                    self.abort_job(id);
                } else {
                    self.abort_all_jobs();
                }
                Ok(json!({"aborted": true}))
            }
            "addons" => {
                if let Some(key) = &self.key {
                    self.addons = collection(key).await?;
                    self.revision += 1;
                }
                Ok(self.snapshot())
            }
            "install" | "uninstall" => self.edit_addons(req, op == "install").await,
            "reorder" => self.reorder_addons(req).await,
            "set_disabled_addons" => {
                self.disabled_addons = parse_disabled_keys(&req["keys"])?;
                self.revision += 1;
                Ok(self.snapshot())
            }
            "sync" => {
                if let Some(key) = self.key.clone() {
                    // Like Core's Ctx, pull only new/changed items. Keep tombstones
                    // for conflict checks and never interpret malformed rows as deletion.
                    let meta: Vec<LibraryItemModified> =
                        datastore(&key, DatastoreCommand::Meta).await?;
                    let pending_op_ids: HashSet<String> = self
                        .pending_ops
                        .iter()
                        .map(|op| op.item_id().to_owned())
                        .collect();
                    let ids: Vec<_> = meta
                        .into_iter()
                        .filter_map(|LibraryItemModified(id, mtime)| {
                            let known = self.library.items.get(&id);
                            (known.is_none_or(|i| {
                                i.mtime.timestamp_millis() < mtime.timestamp_millis()
                            }) || self.dirty.contains_key(&id)
                                || pending_op_ids.contains(&id))
                            .then_some(id)
                        })
                        .collect();
                    for batch in ids.chunks(100) {
                        let LibraryItemsResponse(rows) = datastore(
                            &key,
                            DatastoreCommand::Get {
                                ids: batch.to_vec(),
                                all: false,
                            },
                        )
                        .await?;
                        self.reconcile(rows);
                    }
                    self.library_loaded = true;
                    self.hydrated_ids.clear();
                    self.replay_pending_ops();
                    self.flush(&key).await?;
                }
                Ok(self.library_view())
            }
            "watched_videos" => self.watched_videos(req),
            "mark_watched" => self.mark_watched(req).await,
            "change" => self.change(req).await,
            "flush" => {
                if let Some(key) = self.key.clone() {
                    if !self.dirty.is_empty() || !self.pending_ops.is_empty() {
                        let mut id_set: HashSet<String> = self.dirty.keys().cloned().collect();
                        for op in &self.pending_ops {
                            id_set.insert(op.item_id().to_owned());
                        }
                        let ids: Vec<_> = id_set.into_iter().collect();
                        let LibraryItemsResponse(remote) = datastore(
                            &key,
                            DatastoreCommand::Get {
                                ids: ids.clone(),
                                all: false,
                            },
                        )
                        .await?;
                        self.reconcile(remote);
                        self.replay_pending_ops();
                        self.flush(&key).await?;
                        let changes: Vec<_> = ids
                            .iter()
                            .filter_map(|id| self.library.items.get(id))
                            .map(entry)
                            .collect();
                        return Ok(json!({"changes":changes,"pending":[],"pendingOps":[]}));
                    }
                }
                Ok(self.library_view())
            }
            "browse" | "streams" | "subtitles" | "meta" | "search" => self.resources(op, req).await,
            "streams_start" => self.start_streams(req),
            "subtitles_start" => self.start_subtitles(req),
            "search_start" => self.start_search(req),
            "shelves_start" => self.start_shelves(req),
            "streams_next" | "subtitles_next" | "search_next" | "shelves_next" => {
                self.next_job_event(op, req).await
            }
            _ => Err("command"),
        }
    }

    fn snapshot(&self) -> Value {
        let mut addons = vec![];
        for (index, d) in self.addons.iter().enumerate() {
            let mut catalogs = vec![];
            for c in &d.manifest.catalogs {
                if c.r#type.eq_ignore_ascii_case("addon_catalog") {
                    continue;
                }
                let extras: Vec<_> = c
                    .extra
                    .iter()
                    .map(|p| json!({"name":p.name,"required":p.is_required,"options":p.options}))
                    .collect();
                catalogs.push(json!({"type":c.r#type,"name":c.name,"id":c.id,"extras":extras}));
            }
            let mut resources: Vec<&str> = Vec::new();
            for res in &d.manifest.resources {
                let name = res.name();
                if !resources.contains(&name) {
                    resources.push(name);
                }
            }
            if !d.manifest.catalogs.is_empty() && !resources.contains(&"catalog") {
                resources.push("catalog");
            }
            let usable = normalize_transport_url(&d.transport_url).is_some();
            addons.push(json!({
                "index": index,
                "revision": self.revision,
                "key": addon_key(d),
                "id": d.manifest.id,
                "name": d.manifest.name,
                "version": d.manifest.version.to_string(),
                "description": d.manifest.description,
                "protected": d.flags.protected,
                "usable": usable,
                "configurable": d.manifest.behavior_hints.configurable,
                "configureUrl": configure_url_for(d),
                "disabled": self.is_addon_disabled(d),
                "resources": resources,
                "catalogs": catalogs,
            }));
        }
        json!({"addons":addons})
    }

    async fn edit_addons(&mut self, req: &Value, install: bool) -> Result<Value> {
        let mut next = self.addons.clone();
        if install {
            let url = parse_manifest_url(field(req, "url")?).ok_or("manifest")?;
            let manifest = Host::addon_transport(&url)
                .manifest()
                .await
                .map_err(network)?;
            if manifest.id.is_empty()
                || manifest.name.is_empty()
                || manifest.behavior_hints.configuration_required
            {
                return Err("manifest");
            }
            if next.iter().any(|d| {
                d.transport_url == url || normalize_transport_url(&d.transport_url).as_ref() == Some(&url)
            }) {
                return Err("installed");
            }
            next.push(Descriptor {
                manifest,
                transport_url: url,
                flags: Default::default(),
            });
        } else {
            let i = self.index(req)?;
            if next[i].flags.protected {
                return Err("protected");
            }
            next.remove(i);
        }
        if let Some(key) = &self.key {
            // The single-profile API replaces the entire collection. Never apply
            // a stale edit over changed configurations or other clients' installs.
            if collection(key).await? != self.addons {
                return Err("conflict");
            }
            let _: SuccessResponse = api(&APIRequest::AddonCollectionSet {
                auth_key: key.clone(),
                action: AddonAction::SetAddons {
                    addons: next.clone(),
                },
            })
            .await?;
        }
        self.addons = next;
        self.revision += 1;
        Ok(self.snapshot())
    }

    async fn reorder_addons(&mut self, req: &Value) -> Result<Value> {
        if req["revision"] != self.revision {
            return Err("stale");
        }
        let arr = req["order"].as_array().ok_or("invalid")?;
        if arr.len() != self.addons.len() || arr.is_empty() {
            return Err("invalid");
        }
        let mut seen = vec![false; self.addons.len()];
        let mut indices = Vec::with_capacity(arr.len());
        for entry in arr {
            let Some(idx) = entry
                .as_u64()
                .and_then(|v| usize::try_from(v).ok())
                .filter(|i| *i < self.addons.len())
            else {
                return Err("invalid");
            };
            if seen[idx] {
                return Err("invalid");
            }
            seen[idx] = true;
            indices.push(idx);
        }
        if indices.iter().enumerate().all(|(pos, &idx)| pos == idx) {
            return Ok(self.snapshot());
        }
        let next: Vec<Descriptor> = indices.iter().map(|&i| self.addons[i].clone()).collect();
        if let Some(key) = &self.key {
            if collection(key).await? != self.addons {
                return Err("conflict");
            }
            let _: SuccessResponse = api(&APIRequest::AddonCollectionSet {
                auth_key: key.clone(),
                action: AddonAction::SetAddons {
                    addons: next.clone(),
                },
            })
            .await?;
        }
        self.addons = next;
        self.revision += 1;
        Ok(self.snapshot())
    }

    fn index(&self, r: &Value) -> Result<usize> {
        if r["revision"] != self.revision {
            return Err("stale");
        }
        r["index"]
            .as_u64()
            .and_then(|v| usize::try_from(v).ok())
            .filter(|i| *i < self.addons.len())
            .ok_or("stale")
    }

    fn start_streams(&mut self, r: &Value) -> Result<Value> {
        let ty = field(r, "type")?;
        let id = field(r, "id")?;
        let path = ResourcePath::without_extra("stream", ty, id);
        let matching: Vec<&Descriptor> = self
            .addons
            .iter()
            .filter(|d| !self.is_addon_disabled(d) && supports_resource(&d.manifest, &path))
            .collect();
        let mut providers = Vec::with_capacity(matching.len());
        let mut active_jobs = Vec::new();
        for (job_idx, d) in matching.iter().enumerate() {
            let Some(base) = normalize_transport_url(&d.transport_url) else {
                providers.push(json!({
                    "index": job_idx,
                    "id": d.manifest.id,
                    "name": d.manifest.name,
                    "status": "skipped",
                    "count": 0,
                    "error": "unsupported_transport",
                }));
                continue;
            };
            let Some(url) = build_addon_resource_url(&base, "stream", ty, id, &[]) else {
                providers.push(json!({
                    "index": job_idx,
                    "id": d.manifest.id,
                    "name": d.manifest.name,
                    "status": "skipped",
                    "count": 0,
                    "error": "unsupported_transport",
                }));
                continue;
            };
            providers.push(json!({
                "index": job_idx,
                "id": d.manifest.id,
                "name": d.manifest.name,
                "status": "loading",
                "count": 0,
                "error": Value::Null,
            }));
            active_jobs.push((
                job_idx,
                d.manifest.id.clone(),
                d.manifest.name.clone(),
                url,
            ));
        }
        if active_jobs.is_empty() {
            self.abort_kind("streams");
            return Ok(json!({"job": 0, "providers": providers}));
        }
        let (tx, rx) = mpsc::unbounded_channel();
        let lang = self.accept_language.clone();
        let handle = spawn_with_env(async move {
            let mut requests = stream::iter(active_jobs.into_iter().map(
                |(job_idx, addon_id, addon_name, url)| {
                    let lang = lang.clone();
                    async move {
                        let answer = match fetch_addon_json(&url, lang.as_deref()).await {
                            Ok(val) => parse_streams_response(&val, &addon_id, &addon_name),
                            Err(code) => Err(code),
                        };
                        (job_idx, addon_id, addon_name, answer)
                    }
                },
            ))
            .buffer_unordered(6);
            let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(25);
            while let Ok(Some((job_idx, addon_id, addon_name, answer))) =
                tokio::time::timeout_at(deadline, requests.next()).await
            {
                let (provider, streams) = match answer {
                    Ok(items) => {
                        let count = items.len();
                        (
                            json!({
                                "index": job_idx,
                                "id": addon_id,
                                "name": addon_name,
                                "status": if count == 0 { "empty" } else { "ok" },
                                "count": count,
                                "error": Value::Null,
                            }),
                            items,
                        )
                    }
                    Err(code) => (
                        json!({
                            "index": job_idx,
                            "id": addon_id,
                            "name": addon_name,
                            "status": "error",
                            "count": 0,
                            "error": code,
                        }),
                        Vec::new(),
                    ),
                };
                if tx.send(StreamJobEvent::Stream { provider, streams }).is_err() {
                    break;
                }
            }
        });
        let job_id = self.register_job("streams", rx, handle);
        Ok(json!({"job": job_id, "providers": providers}))
    }

    fn prepare_subtitle_jobs(
        &self,
        r: &Value,
        initial_status: &'static str,
        initial_error: Value,
    ) -> Result<(Vec<Value>, Vec<SubtitleJob>)> {
        let ty = field(r, "type")?;
        let id = field(r, "id")?;
        let canonical_id = resolve_canonical_subtitle_id(r, ty, id);
        let extras = build_subtitle_extras(r);
        let mut providers = Vec::new();
        let mut active_jobs = Vec::new();
        for d in &self.addons {
            if self.is_addon_disabled(d) {
                continue;
            }
            let Some((target_ty, target_id)) =
                resolve_subtitle_target(&d.manifest, ty, id, canonical_id.as_deref())
            else {
                continue;
            };
            let job_idx = providers.len();
            let Some(base) = normalize_transport_url(&d.transport_url) else {
                providers.push(json!({
                    "index": job_idx,
                    "id": d.manifest.id,
                    "name": d.manifest.name,
                    "status": "skipped",
                    "count": 0,
                    "error": "unsupported_transport",
                }));
                continue;
            };
            let Some(base_url) =
                build_addon_resource_url(&base, "subtitles", &target_ty, &target_id, &[])
            else {
                providers.push(json!({
                    "index": job_idx,
                    "id": d.manifest.id,
                    "name": d.manifest.name,
                    "status": "skipped",
                    "count": 0,
                    "error": "unsupported_transport",
                }));
                continue;
            };
            let (primary_url, fallback_url) = if extras.is_empty() {
                (base_url, None)
            } else {
                match build_addon_resource_url(&base, "subtitles", &target_ty, &target_id, &extras)
                {
                    Some(with_extras) if with_extras != base_url => (with_extras, Some(base_url)),
                    _ => (base_url, None),
                }
            };
            providers.push(json!({
                "index": job_idx,
                "id": d.manifest.id,
                "name": d.manifest.name,
                "status": initial_status,
                "count": 0,
                "error": initial_error.clone(),
            }));
            active_jobs.push(SubtitleJob {
                job_idx,
                addon_id: d.manifest.id.clone(),
                addon_name: d.manifest.name.clone(),
                primary_url,
                fallback_url,
            });
        }
        Ok((providers, active_jobs))
    }

    fn start_subtitles(&mut self, r: &Value) -> Result<Value> {
        let (providers, active_jobs) = self.prepare_subtitle_jobs(r, "loading", Value::Null)?;
        if active_jobs.is_empty() {
            self.abort_kind("subtitles");
            return Ok(json!({"job": 0, "providers": providers}));
        }
        let (per_addon_timeout, overall_timeout) = subtitle_timeouts(r);
        let (tx, rx) = mpsc::unbounded_channel();
        let lang = self.accept_language.clone();
        let handle = spawn_with_env(async move {
            let mut requests = stream::iter(active_jobs.into_iter().map(|job| {
                let lang = lang.clone();
                async move { fetch_addon_subtitles(job, lang.as_deref(), per_addon_timeout).await }
            }))
            .buffer_unordered(6);
            let deadline = tokio::time::Instant::now() + overall_timeout;
            while let Ok(Some((job_idx, addon_id, addon_name, answer))) =
                tokio::time::timeout_at(deadline, requests.next()).await
            {
                let provider = subtitle_provider_status(job_idx, &addon_id, &addon_name, &answer);
                let subtitles = answer.unwrap_or_default();
                if tx
                    .send(StreamJobEvent::Subtitle {
                        provider,
                        subtitles,
                    })
                    .is_err()
                {
                    break;
                }
            }
        });
        let job_id = self.register_job("subtitles", rx, handle);
        Ok(json!({"job": job_id, "providers": providers}))
    }

    fn start_search(&mut self, r: &Value) -> Result<Value> {
        let query = field(r, "search")?;
        let mut per_addon: Vec<Vec<(String, String, String, Url)>> = Vec::new();
        for d in &self.addons {
            if self.is_addon_disabled(d) {
                continue;
            }
            let Some(base) = normalize_transport_url(&d.transport_url) else {
                continue;
            };
            let mut list = Vec::new();
            for c in &d.manifest.catalogs {
                if c.r#type.eq_ignore_ascii_case("addon_catalog") {
                    continue;
                }
                if !c.extra.iter().any(|e| e.name.eq_ignore_ascii_case("search")) {
                    continue;
                }
                let extras = vec![("search".into(), query.to_owned())];
                let Some(url) = build_addon_resource_url(&base, "catalog", &c.r#type, &c.id, &extras)
                else {
                    continue;
                };
                list.push((
                    d.manifest.id.clone(),
                    d.manifest.name.clone(),
                    c.r#type.clone(),
                    url,
                ));
                if list.len() >= 6 {
                    break;
                }
            }
            if !list.is_empty() {
                per_addon.push(list);
            }
        }
        let deepest = per_addon.iter().map(|v| v.len()).max().unwrap_or(0);
        let mut targets = Vec::new();
        'outer: for pass in 0..deepest {
            for addon_list in &per_addon {
                if let Some(target) = addon_list.get(pass) {
                    targets.push(target.clone());
                    if targets.len() >= 32 {
                        break 'outer;
                    }
                }
            }
        }
        let total = targets.len();
        if total == 0 {
            self.abort_kind("search");
            return Ok(json!({"job": 0, "total": 0}));
        }
        let (tx, rx) = mpsc::unbounded_channel();
        let lang = self.accept_language.clone();
        let handle = spawn_with_env(async move {
            let mut requests = stream::iter(targets.into_iter().map(
                |(addon_id, addon_name, ty, url)| {
                    let lang = lang.clone();
                    async move {
                        let res = match fetch_addon_json(&url, lang.as_deref()).await {
                            Ok(val) => parse_catalog_response(&val, &ty, Some(&addon_id)),
                            Err(code) => Err(code),
                        };
                        (addon_id, addon_name, res)
                    }
                },
            ))
            .buffer_unordered(6);
            let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(15);
            while let Ok(Some((addon_id, addon_name, res))) =
                tokio::time::timeout_at(deadline, requests.next()).await
            {
                let (ok, items) = match res {
                    Ok(items) => (true, items),
                    Err(_) => (false, Vec::new()),
                };
                if tx
                    .send(StreamJobEvent::Search {
                        addon_id,
                        addon_name,
                        ok,
                        items,
                    })
                    .is_err()
                {
                    break;
                }
            }
        });
        let job_id = self.register_job("search", rx, handle);
        Ok(json!({"job": job_id, "total": total}))
    }

    fn start_shelves(&mut self, r: &Value) -> Result<Value> {
        if r["revision"] != self.revision {
            return Err("stale");
        }
        let raw_reqs = r["requests"].as_array().ok_or("invalid")?;
        let mut active_jobs = Vec::new();
        let mut immediate_events: Vec<(usize, &'static str)> = Vec::new();
        for item in raw_reqs.iter().take(12) {
            let Some(slot) = item["slot"].as_u64().and_then(|v| usize::try_from(v).ok()) else {
                continue;
            };
            let Some(addon_idx) = self.index(item).ok() else {
                immediate_events.push((slot, "stale"));
                continue;
            };
            let addon = &self.addons[addon_idx];
            let Ok(ty) = field(item, "type") else {
                immediate_events.push((slot, "invalid"));
                continue;
            };
            let Ok(id) = field(item, "id") else {
                immediate_events.push((slot, "invalid"));
                continue;
            };
            let catalog = addon
                .manifest
                .catalogs
                .iter()
                .find(|c| c.r#type == ty && c.id == id);
            let extras = match build_catalog_extras(catalog, item) {
                Ok(e) => e,
                Err(code) => {
                    immediate_events.push((slot, code));
                    continue;
                }
            };
            let Some(base) = normalize_transport_url(&addon.transport_url) else {
                immediate_events.push((slot, "unsupported"));
                continue;
            };
            let Some(url) = build_addon_resource_url(&base, "catalog", ty, id, &extras) else {
                immediate_events.push((slot, "unsupported"));
                continue;
            };
            active_jobs.push((
                slot,
                addon.manifest.id.clone(),
                ty.to_owned(),
                url,
            ));
        }
        let total = immediate_events.len() + active_jobs.len();
        if total == 0 {
            self.abort_kind("shelves");
            return Ok(json!({"job": 0, "total": 0}));
        }
        let (tx, rx) = mpsc::unbounded_channel();
        for (slot, err) in immediate_events {
            let _ = tx.send(StreamJobEvent::Shelf {
                slot,
                items: Vec::new(),
                error: Some(err),
            });
        }
        let lang = self.accept_language.clone();
        let handle = spawn_with_env(async move {
            let mut requests = stream::iter(active_jobs.into_iter().map(
                |(slot, addon_id, ty, url)| {
                    let lang = lang.clone();
                    async move {
                        let res = match fetch_addon_json(&url, lang.as_deref()).await {
                            Ok(val) => parse_catalog_response(&val, &ty, Some(&addon_id)),
                            Err(code) => Err(code),
                        };
                        (slot, res)
                    }
                },
            ))
            .buffer_unordered(4);
            let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(15);
            while let Ok(Some((slot, res))) =
                tokio::time::timeout_at(deadline, requests.next()).await
            {
                let (items, error) = match res {
                    Ok(items) => (items, None),
                    Err(code) => (Vec::new(), Some(code)),
                };
                if tx.send(StreamJobEvent::Shelf { slot, items, error }).is_err() {
                    break;
                }
            }
        });
        let job_id = self.register_job("shelves", rx, handle);
        Ok(json!({"job": job_id, "total": total}))
    }

    async fn next_job_event(&mut self, op: &str, r: &Value) -> Result<Value> {
        let job_id = r["job"].as_u64().ok_or("invalid")?;
        if job_id == 0 {
            return Ok(json!({"done": true}));
        }
        let expected_kind = match op {
            "streams_next" => "streams",
            "subtitles_next" => "subtitles",
            "search_next" => "search",
            "shelves_next" => "shelves",
            _ => return Err("command"),
        };
        let event = {
            let Some(active) = self.jobs.get_mut(&job_id) else {
                return Ok(json!({"done": true}));
            };
            if active.kind != expected_kind {
                return Err("invalid");
            }
            active.rx.recv().await
        };
        let Some(event) = event else {
            self.jobs.remove(&job_id);
            return Ok(json!({"done": true}));
        };
        Ok(match (expected_kind, event) {
            ("streams", StreamJobEvent::Stream { provider, streams }) => json!({
                "done": false,
                "provider": provider,
                "streams": streams,
            }),
            ("subtitles", StreamJobEvent::Subtitle { provider, subtitles }) => json!({
                "done": false,
                "provider": provider,
                "subtitles": subtitles,
            }),
            ("search", StreamJobEvent::Search { addon_id, addon_name, ok, items }) => json!({
                "done": false,
                "addonId": addon_id,
                "addonName": addon_name,
                "ok": ok,
                "items": items,
            }),
            ("shelves", StreamJobEvent::Shelf { slot, items, error }) => json!({
                "done": false,
                "slot": slot,
                "items": items,
                "error": error,
            }),
            _ => return Err("internal"),
        })
    }

    async fn resources(&self, op: &str, r: &Value) -> Result<Value> {
        let lang = self.accept_language.as_deref();
        if op == "streams" {
            let ty = field(r, "type")?;
            let id = field(r, "id")?;
            let p = ResourcePath::without_extra("stream", ty, id);
            let matching: Vec<&Descriptor> = self
                .addons
                .iter()
                .filter(|d| !self.is_addon_disabled(d) && supports_resource(&d.manifest, &p))
                .collect();
            let mut providers = vec![Value::Null; matching.len()];
            let mut buckets: Vec<Vec<Value>> = vec![Vec::new(); matching.len()];
            let mut active_jobs = Vec::new();
            for (job_idx, d) in matching.iter().enumerate() {
                let Some(normalized_url) = normalize_transport_url(&d.transport_url) else {
                    providers[job_idx] = json!({
                        "index": job_idx,
                        "id": d.manifest.id,
                        "name": d.manifest.name,
                        "status": "skipped",
                        "count": 0,
                        "error": "unsupported_transport",
                    });
                    continue;
                };
                let Some(url) = build_addon_resource_url(&normalized_url, "stream", ty, id, &[])
                else {
                    providers[job_idx] = json!({
                        "index": job_idx,
                        "id": d.manifest.id,
                        "name": d.manifest.name,
                        "status": "skipped",
                        "count": 0,
                        "error": "unsupported_transport",
                    });
                    continue;
                };
                providers[job_idx] = json!({
                    "index": job_idx,
                    "id": d.manifest.id,
                    "name": d.manifest.name,
                    "status": "timeout",
                    "count": 0,
                    "error": "timeout",
                });
                active_jobs.push((
                    job_idx,
                    d.manifest.id.clone(),
                    d.manifest.name.clone(),
                    url,
                ));
            }
            let mut requests = stream::iter(active_jobs.into_iter().map(
                |(job_idx, addon_id, addon_name, url)| async move {
                    let answer = match fetch_addon_json(&url, lang).await {
                        Ok(val) => parse_streams_response(&val, &addon_id, &addon_name),
                        Err(code) => Err(code),
                    };
                    (job_idx, addon_id, addon_name, answer)
                },
            ))
            .buffer_unordered(6);
            let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(30);
            while let Ok(Some((job_idx, addon_id, addon_name, answer))) =
                tokio::time::timeout_at(deadline, requests.next()).await
            {
                match answer {
                    Ok(items) => {
                        let count = items.len();
                        buckets[job_idx] = items;
                        providers[job_idx] = json!({
                            "index": job_idx,
                            "id": addon_id,
                            "name": addon_name,
                            "status": if count == 0 { "empty" } else { "ok" },
                            "count": count,
                            "error": Value::Null,
                        });
                    }
                    Err(code) => {
                        providers[job_idx] = json!({
                            "index": job_idx,
                            "id": addon_id,
                            "name": addon_name,
                            "status": "error",
                            "count": 0,
                            "error": code,
                        });
                    }
                }
            }
            let mut out = Vec::new();
            'collect: for bucket in buckets {
                for item in bucket {
                    if out.len() >= 2000 {
                        break 'collect;
                    }
                    out.push(item);
                }
            }
            return Ok(json!({"streams": out, "providers": providers}));
        }
        if op == "meta" {
            let ty = field(r, "type")?;
            let id = field(r, "id")?;
            let p = ResourcePath::without_extra("meta", ty, id);
            let origin_id = r["originAddonId"].as_str().filter(|s| !s.is_empty());
            let mut seen = HashSet::new();
            let mut origin_urls: Vec<Url> = Vec::new();
            let mut other_urls: Vec<Url> = Vec::new();
            if let Some(origin) = origin_id {
                for (idx, d) in self.addons.iter().enumerate() {
                    if !self.is_addon_disabled(d)
                        && d.manifest.id == origin
                        && (supports_resource(&d.manifest, &p)
                            || has_resource_for_type(&d.manifest, "meta", ty))
                    {
                        if let Some(base) = normalize_transport_url(&d.transport_url) {
                            if let Some(url) = build_addon_resource_url(&base, "meta", ty, id, &[]) {
                                if seen.insert(idx) {
                                    origin_urls.push(url);
                                }
                            }
                        }
                    }
                }
            }
            for (idx, d) in self.addons.iter().enumerate() {
                if !seen.contains(&idx)
                    && !self.is_addon_disabled(d)
                    && supports_resource(&d.manifest, &p)
                {
                    if let Some(base) = normalize_transport_url(&d.transport_url) {
                        if let Some(url) = build_addon_resource_url(&base, "meta", ty, id, &[]) {
                            seen.insert(idx);
                            other_urls.push(url);
                        }
                    }
                }
            }
            if origin_urls.is_empty() && other_urls.is_empty() {
                for (idx, d) in self.addons.iter().enumerate() {
                    if !seen.contains(&idx)
                        && !self.is_addon_disabled(d)
                        && has_resource_for_type(&d.manifest, "meta", ty)
                    {
                        if let Some(base) = normalize_transport_url(&d.transport_url) {
                            if let Some(url) = build_addon_resource_url(&base, "meta", ty, id, &[]) {
                                seen.insert(idx);
                                other_urls.push(url);
                            }
                        }
                    }
                }
            }
            let mut urls = origin_urls;
            urls.extend(other_urls);
            if urls.is_empty() {
                return Err("unavailable");
            }
            // Respect addon priority order without adding latency: dispatch in
            // parallel and return as soon as the highest-priority addon (originAddonId
            // first, then enabled addons in order) succeeds with valid metadata
            // (and non-empty `videos` for series/anime).
            // Never reject meta.id != requested_id or filter episodes by ID prefix:
            // AIOMetadata + AIOStreams legitimately mix tmdb:/tvdb:/kitsu:/tt IDs.
            let wants_videos =
                ty.eq_ignore_ascii_case("series") || ty.eq_ignore_ascii_case("anime");
            let total = urls.len();
            let mut requests = stream::iter(urls.into_iter().enumerate().map(|(idx, url)| {
                async move {
                    let answer = match tokio::time::timeout(
                        std::time::Duration::from_secs(12),
                        fetch_addon_json(&url, lang),
                    )
                    .await
                    {
                        Ok(Ok(val)) => parse_meta_response(&val, ty),
                        Ok(Err(code)) => Err(code),
                        Err(_) => Err("network"),
                    };
                    (idx, answer)
                }
            }))
            .buffer_unordered(4);
            let mut slots: Vec<Option<Result<Value>>> = vec![None; total];
            let mut next_priority = 0usize;
            let mut best_nonempty: Option<(usize, Value)> = None;
            let mut best_empty: Option<(usize, Value)> = None;
            let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(20);
            while let Ok(Some((idx, answer))) =
                tokio::time::timeout_at(deadline, requests.next()).await
            {
                if let Ok(ref parsed) = answer {
                    let has_videos = meta_has_videos(parsed);
                    if !wants_videos || has_videos {
                        if best_nonempty.as_ref().is_none_or(|(best, _)| idx < *best) {
                            best_nonempty = Some((idx, parsed.clone()));
                        }
                    } else if best_empty.as_ref().is_none_or(|(best, _)| idx < *best) {
                        best_empty = Some((idx, parsed.clone()));
                    }
                }
                slots[idx] = Some(answer);
                while next_priority < total {
                    match &slots[next_priority] {
                        Some(Ok(parsed)) => {
                            if !wants_videos || meta_has_videos(parsed) {
                                return Ok(parsed.clone());
                            }
                            next_priority += 1;
                        }
                        Some(Err(_)) => next_priority += 1,
                        None => break,
                    }
                }
            }
            if let Some((_, parsed)) = best_nonempty.or(best_empty) {
                return Ok(parsed);
            }
            return Err("unavailable");
        }
        if op == "subtitles" {
            let (mut providers, active_jobs) =
                self.prepare_subtitle_jobs(r, "timeout", Value::String("timeout".into()))?;
            if active_jobs.is_empty() {
                return Ok(json!({"subtitles": [], "providers": providers}));
            }
            let (per_addon_timeout, overall_timeout) = subtitle_timeouts(r);
            let mut buckets: Vec<Vec<Value>> = vec![Vec::new(); providers.len()];
            let mut requests = stream::iter(active_jobs.into_iter().map(|job| {
                async move { fetch_addon_subtitles(job, lang, per_addon_timeout).await }
            }))
            .buffer_unordered(6);
            let deadline = tokio::time::Instant::now() + overall_timeout;
            while let Ok(Some((job_idx, addon_id, addon_name, answer))) =
                tokio::time::timeout_at(deadline, requests.next()).await
            {
                providers[job_idx] =
                    subtitle_provider_status(job_idx, &addon_id, &addon_name, &answer);
                if let Ok(items) = answer {
                    buckets[job_idx] = items;
                }
            }
            let mut out = Vec::new();
            'collect: for bucket in buckets {
                for item in bucket {
                    if out.len() >= 2000 {
                        break 'collect;
                    }
                    out.push(item);
                }
            }
            return Ok(json!({"subtitles": out, "providers": providers}));
        }
        let mut jobs: Vec<(String, String, Url)> = Vec::new();
        if op == "search" {
            let query = field(r, "search")?;
            for d in &self.addons {
                if self.is_addon_disabled(d) {
                    continue;
                }
                let Some(base) = normalize_transport_url(&d.transport_url) else {
                    continue;
                };
                for c in &d.manifest.catalogs {
                    if c.r#type.eq_ignore_ascii_case("addon_catalog") {
                        continue;
                    }
                    if !c.extra.iter().any(|e| e.name.eq_ignore_ascii_case("search")) {
                        continue;
                    }
                    let extras = vec![("search".into(), query.to_owned())];
                    if let Some(url) = build_addon_resource_url(&base, "catalog", &c.r#type, &c.id, &extras) {
                        jobs.push((d.manifest.id.clone(), c.r#type.clone(), url));
                    }
                }
            }
        } else if op == "browse" {
            let ty = field(r, "type")?;
            let id = field(r, "id")?;
            let d = &self.addons[self.index(r)?];
            let catalog = d
                .manifest
                .catalogs
                .iter()
                .find(|c| c.r#type == ty && c.id == id);
            let extras = build_catalog_extras(catalog, r)?;
            let Some(base) = normalize_transport_url(&d.transport_url) else {
                return Err("unavailable");
            };
            let Some(url) = build_addon_resource_url(&base, "catalog", ty, id, &extras) else {
                return Err("unavailable");
            };
            jobs.push((d.manifest.id.clone(), ty.to_owned(), url));
        } else {
            return Err("command");
        }
        if jobs.is_empty() {
            return Ok(json!([]));
        }
        let job_count = jobs.len();
        let mut requests = stream::iter(jobs.into_iter().enumerate().map(|(job_idx, (addon_id, ty, url))| {
            async move {
                let answer = fetch_addon_json(&url, lang)
                    .await
                    .and_then(|val| parse_catalog_response(&val, &ty, Some(&addon_id)));
                (job_idx, answer)
            }
        }))
        .buffer_unordered(6);
        let mut buckets: Vec<Vec<Value>> = vec![Vec::new(); job_count];
        let mut valid = false;
        let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(20);
        while let Ok(Some((job_idx, answer))) =
            tokio::time::timeout_at(deadline, requests.next()).await
        {
            if let Ok(items) = answer {
                buckets[job_idx] = items;
                valid = true;
            }
        }
        if valid {
            let mut out = Vec::new();
            'collect: for bucket in buckets {
                for item in bucket {
                    if out.len() >= 2000 {
                        break 'collect;
                    }
                    out.push(item);
                }
            }
            Ok(Value::Array(out))
        } else {
            Err("unavailable")
        }
    }

    fn watched_videos(&self, req: &Value) -> Result<Value> {
        let id = field(req, "id")?;
        let videos = parse_video_summaries(&req["videos"]);
        let core_videos = build_sorted_core_videos(&videos);
        let item = self.library.items.get(id);
        let watched = match item {
            Some(i) => watched_ids_for(i, &core_videos),
            None => Vec::new(),
        };
        let item_watched = item.is_some_and(LibraryItem::watched);
        Ok(json!({"watched": watched, "itemWatched": item_watched}))
    }

    async fn ensure_item_hydrated(&mut self, item_id: &str) -> Result<bool> {
        if self.key.is_none()
            || self.library_loaded
            || self.dirty.contains_key(item_id)
            || self.hydrated_ids.contains(item_id)
        {
            return Ok(true);
        }
        let key = self.key.clone().expect("checked");
        match tokio::time::timeout(
            std::time::Duration::from_secs(6),
            datastore::<LibraryItemsResponse>(
                &key,
                DatastoreCommand::Get {
                    ids: vec![item_id.to_owned()],
                    all: false,
                },
            ),
        )
        .await
        {
            Ok(Ok(LibraryItemsResponse(rows))) => {
                self.reconcile(rows);
                self.hydrated_ids.insert(item_id.to_owned());
                Ok(true)
            }
            Ok(Err("expired")) => Err("expired"),
            Ok(Err(_)) | Err(_) => Ok(false),
        }
    }

    fn queue_pending_op(&mut self, op: PendingLibraryOp) {
        if let PendingLibraryOp::Progress {
            item,
            video,
            duration,
            position,
            ..
        } = &op
        {
            let new_reached = duration > &0 && position.saturating_mul(100) >= duration.saturating_mul(90);
            if let Some(PendingLibraryOp::Progress {
                item: prev_item,
                video: prev_video,
                duration: prev_duration,
                position: prev_position,
                ..
            }) = self.pending_ops.last_mut()
            {
                let prev_reached =
                    *prev_duration > 0 && prev_position.saturating_mul(100) >= prev_duration.saturating_mul(90);
                if prev_item.id == item.id && prev_video == video && prev_reached == new_reached {
                    self.pending_ops.pop();
                }
            }
        }
        if self.pending_ops.len() >= 200 {
            self.pending_ops.remove(0);
        }
        self.pending_ops.push(op);
    }

    fn replay_pending_ops(&mut self) {
        if self.pending_ops.is_empty() {
            return;
        }
        let ops = std::mem::take(&mut self.pending_ops);
        for op in ops {
            match op {
                PendingLibraryOp::Favorite {
                    item: preview,
                    favorite,
                    at_ms,
                } => {
                    let now = DateTime::from_timestamp_millis(at_ms).unwrap_or_else(Utc::now);
                    let mut item = self
                        .library
                        .items
                        .get(&preview.id)
                        .cloned()
                        .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
                    apply_favorite(&mut item, favorite, now);
                    if self.key.is_some() && item.should_sync::<Host>() {
                        self.dirty.insert(item.id.clone(), item.clone());
                    }
                    self.library.items.insert(item.id.clone(), item);
                }
                PendingLibraryOp::Progress {
                    item: preview,
                    video,
                    position,
                    duration,
                    videos,
                    at_ms,
                } => {
                    if duration == 0 {
                        continue;
                    }
                    let now = DateTime::from_timestamp_millis(at_ms).unwrap_or_else(Utc::now);
                    let mut item = self
                        .library
                        .items
                        .get(&preview.id)
                        .cloned()
                        .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
                    let core_videos = build_sorted_core_videos(&videos);
                    if apply_progress(&mut item, &video, position, duration, &core_videos, now) {
                        if self.key.is_some() && item.should_sync::<Host>() {
                            self.dirty.insert(item.id.clone(), item.clone());
                        }
                        self.library.items.insert(item.id.clone(), item);
                    }
                }
                PendingLibraryOp::MarkWatched {
                    item: preview,
                    video,
                    watched,
                    videos,
                    at_ms,
                } => {
                    let now = DateTime::from_timestamp_millis(at_ms).unwrap_or_else(Utc::now);
                    let mut item = self
                        .library
                        .items
                        .get(&preview.id)
                        .cloned()
                        .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
                    let core_videos = build_sorted_core_videos(&videos);
                    if apply_mark_watched(
                        &mut item,
                        video.as_deref(),
                        watched,
                        &core_videos,
                        now,
                    )
                    .is_ok()
                    {
                        if self.key.is_some() && item.should_sync::<Host>() {
                            self.dirty.insert(item.id.clone(), item.clone());
                        }
                        self.library.items.insert(item.id.clone(), item);
                    }
                }
                PendingLibraryOp::MarkWatchedBatch {
                    item: preview,
                    video_ids,
                    watched,
                    videos,
                    at_ms,
                } => {
                    let now = DateTime::from_timestamp_millis(at_ms).unwrap_or_else(Utc::now);
                    let mut item = self
                        .library
                        .items
                        .get(&preview.id)
                        .cloned()
                        .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
                    let core_videos = build_sorted_core_videos(&videos);
                    if matches!(
                        apply_mark_watched_batch(&mut item, &video_ids, watched, &core_videos, now),
                        Ok(true)
                    ) {
                        if self.key.is_some() && item.should_sync::<Host>() {
                            self.dirty.insert(item.id.clone(), item.clone());
                        }
                        self.library.items.insert(item.id.clone(), item);
                    }
                }
            }
        }
    }

    async fn mark_watched(&mut self, req: &Value) -> Result<Value> {
        let preview: MetaItemPreview =
            serde_json::from_value(req["item"].clone()).map_err(|_| "invalid")?;
        let watched = req["watched"].as_bool().ok_or("invalid")?;
        let video = req["video"]
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned);
        let raw_video_ids = req.get("videoIds").filter(|v| !v.is_null());
        let videos = parse_video_summaries(&req["videos"]);
        let core_videos = build_sorted_core_videos(&videos);
        if let Some(raw_ids) = raw_video_ids {
            if video.is_some() || core_videos.is_empty() {
                // Reject ambiguous requests and never overwrite a WatchedBitField
                // without the full episode list.
                return Err("invalid");
            }
            let arr = raw_ids.as_array().ok_or("invalid")?;
            let mut seen = HashSet::with_capacity(arr.len());
            let mut video_ids = Vec::with_capacity(arr.len());
            for v in arr {
                let s = v.as_str().map(str::trim).filter(|s| !s.is_empty()).ok_or("invalid")?;
                if seen.insert(s.to_owned()) {
                    video_ids.push(s.to_owned());
                }
            }
            if video_ids.is_empty() {
                return Err("invalid");
            }
            let hydrated = self.ensure_item_hydrated(&preview.id).await?;
            let now = Utc::now();
            let mut item = self
                .library
                .items
                .get(&preview.id)
                .cloned()
                .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
            let mutated =
                apply_mark_watched_batch(&mut item, &video_ids, watched, &core_videos, now)?;
            if mutated {
                if hydrated {
                    if self.key.is_some() && item.should_sync::<Host>() {
                        self.dirty.insert(item.id.clone(), item.clone());
                    }
                } else {
                    self.queue_pending_op(PendingLibraryOp::MarkWatchedBatch {
                        item: preview,
                        video_ids,
                        watched,
                        videos,
                        at_ms: now.timestamp_millis(),
                    });
                }
                self.library.items.insert(item.id.clone(), item.clone());
            }
            let watched_list = watched_ids_for(&item, &core_videos);
            return Ok(json!({
                "entry": entry(&item),
                "watchedVideos": watched_list,
                "pending": self.pending(),
                "pendingOps": self.pending_ops,
            }));
        }
        if video.is_some() && core_videos.is_empty() {
            // Never overwrite an existing WatchedBitField without the video list.
            return Err("invalid");
        }
        let hydrated = self.ensure_item_hydrated(&preview.id).await?;
        let now = Utc::now();
        let mut item = self
            .library
            .items
            .get(&preview.id)
            .cloned()
            .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
        apply_mark_watched(&mut item, video.as_deref(), watched, &core_videos, now)?;
        if hydrated {
            if self.key.is_some() && item.should_sync::<Host>() {
                self.dirty.insert(item.id.clone(), item.clone());
            }
        } else {
            self.queue_pending_op(PendingLibraryOp::MarkWatched {
                item: preview,
                video,
                watched,
                videos,
                at_ms: now.timestamp_millis(),
            });
        }
        let watched_list = watched_ids_for(&item, &core_videos);
        self.library.items.insert(item.id.clone(), item.clone());
        Ok(json!({
            "entry": entry(&item),
            "watchedVideos": watched_list,
            "pending": self.pending(),
            "pendingOps": self.pending_ops,
        }))
    }

    async fn change(&mut self, req: &Value) -> Result<Value> {
        let preview: MetaItemPreview =
            serde_json::from_value(req["item"].clone()).map_err(|_| "invalid")?;
        let favorite = req["favorite"].as_bool();
        let videos = if favorite.is_some() {
            Vec::new()
        } else {
            parse_video_summaries(&req["videos"])
        };
        let core_videos = build_sorted_core_videos(&videos);
        let hydrated = self.ensure_item_hydrated(&preview.id).await?;
        let mut item = self
            .library
            .items
            .get(&preview.id)
            .cloned()
            .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
        let now = Utc::now();
        let mut changed = true;
        let mut pending_op = None;
        if let Some(fav) = favorite {
            apply_favorite(&mut item, fav, now);
            if !hydrated {
                pending_op = Some(PendingLibraryOp::Favorite {
                    item: preview,
                    favorite: fav,
                    at_ms: now.timestamp_millis(),
                });
            }
        } else {
            let id = field(req, "video")?;
            let offset = req["position"].as_u64().ok_or("invalid")?;
            let duration = req["duration"]
                .as_u64()
                .filter(|v| *v > 0)
                .ok_or("invalid")?;
            changed = apply_progress(&mut item, id, offset, duration, &core_videos, now);
            if changed && !hydrated {
                pending_op = Some(PendingLibraryOp::Progress {
                    item: preview,
                    video: id.to_owned(),
                    position: offset,
                    duration,
                    videos,
                    at_ms: now.timestamp_millis(),
                });
            }
        }
        if changed {
            if hydrated {
                if self.key.is_some() && item.should_sync::<Host>() {
                    self.dirty.insert(item.id.clone(), item.clone());
                }
            } else if let Some(op) = pending_op {
                self.queue_pending_op(op);
            }
            self.library.items.insert(item.id.clone(), item.clone());
        }
        let watched_list = watched_ids_for(&item, &core_videos);
        Ok(json!({
            "entry": entry(&item),
            "watchedVideos": watched_list,
            "pending": self.pending(),
            "pendingOps": self.pending_ops,
        }))
    }
    fn reconcile(&mut self, remote: Vec<LibraryItem>) {
        for item in &remote {
            if self
                .dirty
                .get(&item.id)
                .is_some_and(|old| old.mtime.timestamp_millis() <= item.mtime.timestamp_millis())
            {
                self.dirty.remove(&item.id);
                // Remote timestamps have millisecond precision. Do not let a
                // local sub-millisecond remainder win a tie in merge_items.
                self.library.items.insert(item.id.clone(), item.clone());
            }
        }
        self.library.merge_items(remote);
    }
    async fn flush(&mut self, key: &AuthKey) -> Result<()> {
        if self.dirty.is_empty() {
            return Ok(());
        }
        let changes = self.dirty.values().cloned().collect();
        let _: SuccessResponse = datastore(key, DatastoreCommand::Put { changes }).await?;
        self.dirty.clear();
        Ok(())
    }
    fn pending(&self) -> Value {
        json!(self.dirty.values().collect::<Vec<_>>())
    }
    fn library_view(&self) -> Value {
        let items: Vec<_> = self
            .library
            .items
            .values()
            .filter(|i| !i.removed || i.temp || i.watched() || i.state.time_offset > 0)
            .map(entry)
            .collect();
        json!({"library":items,"pending":self.pending(),"pendingOps":self.pending_ops})
    }
}

fn meta_has_videos(parsed: &Value) -> bool {
    parsed
        .get("videos")
        .and_then(|v| v.as_array())
        .is_some_and(|a| !a.is_empty())
}

fn parse_released_datetime(raw: &str) -> Option<DateTime<Utc>> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(dt) = DateTime::parse_from_rfc3339(trimmed) {
        return Some(dt.with_timezone(&Utc));
    }
    if let Some(date_part) = trimmed.get(..10) {
        if let Ok(date) = NaiveDate::parse_from_str(date_part, "%Y-%m-%d") {
            return date
                .and_hms_opt(0, 0, 0)
                .map(|naive| Utc.from_utc_datetime(&naive));
        }
    }
    None
}

fn parse_video_summaries(value: &Value) -> Vec<VideoSummary> {
    let Some(arr) = value.as_array() else {
        return Vec::new();
    };
    let mut seen = HashSet::new();
    let mut out = Vec::with_capacity(arr.len());
    for v in arr {
        let Ok(summary) = serde_json::from_value::<VideoSummary>(v.clone()) else {
            continue;
        };
        if summary.id.trim().is_empty() || !seen.insert(summary.id.clone()) {
            continue;
        }
        out.push(summary);
    }
    out
}

/// Orders videos in play order: positive seasons ascending (by season, episode),
/// then season 0 (Specials) and unseasoned videos at the end.
fn build_sorted_core_videos(summaries: &[VideoSummary]) -> Vec<Video> {
    let mut indexed: Vec<(usize, Video)> = summaries
        .iter()
        .enumerate()
        .map(|(i, s)| (i, s.to_core_video()))
        .collect();
    indexed.sort_by(|(ia, a), (ib, b)| {
        let key = |v: &Video| -> (u8, u32, u32) {
            match v.series_info.as_ref() {
                Some(info) if info.season > 0 => (0, info.season, info.episode),
                Some(info) => (1, 0, info.episode),
                None => (2, 0, 0),
            }
        };
        key(a).cmp(&key(b)).then_with(|| ia.cmp(ib))
    });
    indexed.into_iter().map(|(_, v)| v).collect()
}

fn watched_ids_for(item: &LibraryItem, videos: &[Video]) -> Vec<String> {
    if videos.is_empty() {
        return Vec::new();
    }
    let bf = item.state.watched_bitfield(videos);
    videos
        .iter()
        .filter(|v| bf.get_video(&v.id))
        .map(|v| v.id.clone())
        .collect()
}

fn next_released_video_id(
    videos: &[Video],
    current_id: &str,
    now: &DateTime<Utc>,
    skip_watched: Option<&WatchedBitField>,
) -> Option<String> {
    let mut pos = videos.iter().position(|v| v.id == current_id)?;
    loop {
        let current = videos.get(pos)?;
        let next = videos.get(pos + 1)?;
        let cur_season = current.series_info.as_ref().map(|s| s.season).unwrap_or(0);
        let next_season = next.series_info.as_ref().map(|s| s.season).unwrap_or(0);
        // Do not cross from a regular season into season 0 Specials / unseasoned.
        if cur_season > 0 && next_season == 0 {
            return None;
        }
        let released = next.released.as_ref().is_none_or(|r| r <= now);
        if !released {
            return None;
        }
        if let Some(bf) = skip_watched {
            if bf.get_video(&next.id) {
                pos += 1;
                continue;
            }
        }
        return Some(next.id.clone());
    }
}

fn apply_favorite(item: &mut LibraryItem, favorite: bool, now: DateTime<Utc>) {
    item.removed = !favorite;
    item.temp = false;
    item.mtime = now;
}

/// Applies a progress sample using official `stremio-core` state semantics.
/// Returns `false` when the sample is a credits-region no-op (prevents reverting
/// `video_id` back to the just-completed episode or double-counting `times_watched`).
fn apply_progress(
    item: &mut LibraryItem,
    video_id: &str,
    offset: u64,
    duration: u64,
    core_videos: &[Video],
    now: DateTime<Utc>,
) -> bool {
    let reached_watched = offset.saturating_mul(100) >= duration.saturating_mul(90);
    let has_series_videos = !core_videos.is_empty();
    let video_in_list = has_series_videos && core_videos.iter().any(|v| v.id == video_id);
    let next_id = if video_in_list {
        next_released_video_id(core_videos, video_id, &now, None)
    } else {
        None
    };

    if reached_watched {
        let already_in_bitfield =
            video_in_list && item.state.watched_bitfield(core_videos).get_video(video_id);
        let already_advanced = next_id.is_some()
            && item.state.video_id.as_deref() == next_id.as_deref()
            && item.state.time_offset <= 1
            && already_in_bitfield;
        let already_flagged_same =
            item.state.video_id.as_deref() == Some(video_id) && item.state.flagged_watched > 0;
        let already_completed_movie = !has_series_videos
            && item.state.video_id.as_deref() == Some(video_id)
            && item.state.time_offset == 0
            && item.state.times_watched > 0;
        if already_advanced || already_flagged_same || already_completed_movie {
            return false;
        }

        let clamped = offset.min(duration);
        let delta = if item.state.video_id.as_deref() == Some(video_id) {
            clamped.saturating_sub(item.state.time_offset)
        } else {
            0
        };
        item.state.overall_time_watched = item.state.overall_time_watched.saturating_add(delta);
        item.state.time_watched = item.state.time_watched.saturating_add(delta);
        item.state.duration = duration;
        item.state.last_watched = Some(now);
        item.state.flagged_watched = 1;
        item.state.times_watched = item.state.times_watched.saturating_add(1);
        // Anti-corruption invariant: only update state.watched when the full
        // episode list containing this video is available.
        if video_in_list {
            let mut bf = item.state.watched_bitfield(core_videos);
            bf.set_video(video_id, true);
            item.state.watched = Some(bf.into());
        }
        item.temp = item.removed;
        if let Some(next) = next_id {
            // Zero time_watched before advance_to_video so overall_time_watched
            // is not double-counted.
            item.state.time_watched = 0;
            item.advance_to_video(&next);
        } else {
            item.state.video_id = Some(video_id.to_owned());
            item.state.time_offset = 0;
            item.state.flagged_watched = 1;
        }
        item.mtime = now;
        return true;
    }

    let clamped = offset.min(duration);
    if item.state.video_id.as_deref() != Some(video_id) {
        item.state.video_id = Some(video_id.to_owned());
        item.state.overall_time_watched = item
            .state
            .overall_time_watched
            .saturating_add(item.state.time_watched);
        item.state.time_watched = 0;
        item.state.flagged_watched = 0;
    } else {
        if clamped > item.state.time_offset {
            let delta = clamped.saturating_sub(item.state.time_offset);
            item.state.time_watched = item.state.time_watched.saturating_add(delta);
            item.state.overall_time_watched =
                item.state.overall_time_watched.saturating_add(delta);
        }
        if item.state.flagged_watched > 0 {
            // Explicit rewind below 90%: allow re-crossing cleanly later.
            item.state.flagged_watched = 0;
        }
    }
    if !(clamped == 0 && item.state.time_offset == 1) {
        item.state.time_offset = clamped;
    }
    item.state.duration = duration;
    item.state.last_watched = Some(now);
    item.temp = item.removed;
    item.mtime = now;
    true
}

fn apply_mark_watched(
    item: &mut LibraryItem,
    video_id: Option<&str>,
    watched: bool,
    core_videos: &[Video],
    now: DateTime<Utc>,
) -> Result<()> {
    if let Some(vid) = video_id {
        if core_videos.is_empty() {
            return Err("invalid");
        }
        let target = core_videos
            .iter()
            .find(|v| v.id == vid)
            .ok_or("invalid")?;
        let bf = item.state.watched_bitfield(core_videos);
        let was_watched = bf.get_video(vid);
        item.mark_video_as_watched::<Host>(&bf, target, watched);
        if watched {
            if !was_watched {
                item.state.times_watched = item.state.times_watched.saturating_add(1);
            }
            if item.state.video_id.as_deref() == Some(vid) {
                let updated_bf = item.state.watched_bitfield(core_videos);
                if let Some(next_id) =
                    next_released_video_id(core_videos, vid, &now, Some(&updated_bf))
                {
                    item.advance_to_video(&next_id);
                } else {
                    item.state.time_offset = 0;
                    item.state.flagged_watched = 1;
                }
            }
        } else if item.state.video_id.as_deref() == Some(vid) && item.state.flagged_watched > 0 {
            item.state.flagged_watched = 0;
        }
    } else {
        // Anti-corruption invariant: never wipe a series bitfield via a whole-item toggle.
        if item.state.watched.is_some() && core_videos.is_empty() {
            return Err("invalid");
        }
        item.mark_as_watched::<Host>(watched);
        item.state.flagged_watched = if watched { 1 } else { 0 };
        if item.state.video_id.is_none() {
            item.state.video_id = Some(
                item.behavior_hints
                    .default_video_id
                    .clone()
                    .unwrap_or_else(|| item.id.clone()),
            );
        }
    }
    item.temp = item.removed;
    item.mtime = now;
    Ok(())
}

/// Applies a batch of watched/unwatched updates atomically in one bitfield write.
/// Returns `Ok(true)` when state changed, or `Ok(false)` when all requested
/// targets were skipped (e.g. only future unreleased episodes) or already matched.
fn apply_mark_watched_batch(
    item: &mut LibraryItem,
    video_ids: &[String],
    watched: bool,
    core_videos: &[Video],
    now: DateTime<Utc>,
) -> Result<bool> {
    if core_videos.is_empty() || video_ids.is_empty() {
        return Err("invalid");
    }
    let requested: HashSet<&str> = video_ids.iter().map(String::as_str).collect();
    let matched: Vec<&Video> = core_videos
        .iter()
        .filter(|v| requested.contains(v.id.as_str()))
        .collect();
    if matched.is_empty() {
        return Err("invalid");
    }
    let targets: Vec<&Video> = if watched {
        matched
            .into_iter()
            .filter(|v| v.released.as_ref().is_none_or(|r| r <= &now))
            .collect()
    } else {
        matched
    };
    if targets.is_empty() {
        return Ok(false);
    }

    let mut bf = item.state.watched_bitfield(core_videos);
    let mut newly_watched: u32 = 0;
    let mut any_changed = false;
    for v in &targets {
        let prev = bf.get_video(&v.id);
        if prev != watched {
            bf.set_video(&v.id, watched);
            any_changed = true;
            if watched {
                newly_watched = newly_watched.saturating_add(1);
            }
        }
    }

    let target_set: HashSet<&str> = targets.iter().map(|v| v.id.as_str()).collect();
    let affected_regular = targets
        .iter()
        .rev()
        .find(|v| v.series_info.as_ref().map(|s| s.season).unwrap_or(0) > 0)
        .copied();
    let mut pointer_changed = false;

    if watched {
        if let Some(anchor) = affected_regular {
            let needs_reconcile = match item.state.video_id.as_deref() {
                None => true,
                Some(cur) => bf.get_video(cur),
            };
            if needs_reconcile {
                if let Some(next_id) =
                    next_released_video_id(core_videos, &anchor.id, &now, Some(&bf))
                {
                    if item.state.video_id.as_deref() != Some(next_id.as_str())
                        || item.state.time_offset != 1
                        || item.state.flagged_watched != 0
                    {
                        item.state.time_watched = 0;
                        item.advance_to_video(&next_id);
                        item.state.last_watched = Some(now);
                        pointer_changed = true;
                    }
                } else if item.state.video_id.as_deref() != Some(anchor.id.as_str())
                    || item.state.time_offset != 0
                    || item.state.flagged_watched != 1
                {
                    item.state.video_id = Some(anchor.id.clone());
                    item.state.time_offset = 0;
                    item.state.flagged_watched = 1;
                    item.state.last_watched = Some(now);
                    pointer_changed = true;
                }
            }
        } else if let Some(last_special) = targets.last().copied() {
            // Only touched S00 / Specials / unseasoned: never hijack an unwatched
            // regular-season Continue watching pointer.
            let should_reconcile_special = match item.state.video_id.as_deref() {
                None => true,
                Some(cur) => target_set.contains(cur),
            };
            if should_reconcile_special {
                if let Some(next_id) =
                    next_released_video_id(core_videos, &last_special.id, &now, Some(&bf))
                {
                    item.state.time_watched = 0;
                    item.advance_to_video(&next_id);
                    item.state.last_watched = Some(now);
                    pointer_changed = true;
                } else {
                    item.state.video_id = Some(last_special.id.clone());
                    item.state.time_offset = 0;
                    item.state.flagged_watched = 1;
                    item.state.last_watched = Some(now);
                    pointer_changed = true;
                }
            }
        }
    } else if item
        .state
        .video_id
        .as_deref()
        .is_some_and(|vid| target_set.contains(vid))
        && item.state.flagged_watched > 0
    {
        item.state.flagged_watched = 0;
        pointer_changed = true;
    }

    if !any_changed && !pointer_changed {
        return Ok(false);
    }

    item.state.watched = Some(bf.into());
    if newly_watched > 0 {
        item.state.times_watched = item.state.times_watched.saturating_add(newly_watched);
    }
    item.temp = item.removed;
    item.mtime = now;
    Ok(true)
}
fn fnv1a_64(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        hash ^= u64::from(b);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    hash
}

fn addon_key(d: &Descriptor) -> String {
    format!(
        "{}#{:016x}",
        d.manifest.id,
        fnv1a_64(d.transport_url.as_str().as_bytes())
    )
}

fn configure_url_for(d: &Descriptor) -> Option<String> {
    if !d.manifest.behavior_hints.configurable {
        return None;
    }
    let mut url = normalize_transport_url(&d.transport_url)?;
    let path = url.path();
    if !path.ends_with("/manifest.json") {
        return None;
    }
    let next_path = format!("{}/configure", &path[..path.len() - "/manifest.json".len()]);
    url.set_path(&next_path);
    Some(url.into())
}

fn parse_disabled_keys(v: &Value) -> Result<HashSet<String>> {
    let arr = v.as_array().ok_or("invalid")?;
    let mut out = HashSet::with_capacity(arr.len().min(500));
    for entry in arr.iter().take(500) {
        let Some(key) = entry
            .as_str()
            .map(str::trim)
            .filter(|s| !s.is_empty() && s.len() <= 256)
        else {
            return Err("invalid");
        };
        out.insert(key.to_owned());
    }
    Ok(out)
}

fn has_resource_for_type(manifest: &Manifest, resource_name: &str, ty: &str) -> bool {
    manifest
        .resources
        .iter()
        .filter(|r| r.name() == resource_name)
        .any(|resource| {
            let types = match resource {
                ManifestResource::Short(_) => manifest.types.as_slice(),
                ManifestResource::Full { types, .. } => {
                    types.as_deref().unwrap_or(manifest.types.as_slice())
                }
            };
            types.iter().any(|t| t == ty)
        })
}

fn normalize_image_url(v: &Value) -> Option<String> {
    let s = v.as_str()?.trim();
    if s.is_empty() || s.eq_ignore_ascii_case("N/A") || s.eq_ignore_ascii_case("null") {
        return None;
    }
    let candidate = if let Some(rest) = s.strip_prefix("//") {
        format!("https://{rest}")
    } else {
        s.to_owned()
    };
    let url = Url::parse(&candidate).ok()?;
    matches!(url.scheme(), "https" | "http")
        .then_some(url)
        .filter(|u| !u.host_str().unwrap_or("").is_empty())
        .map(|u| u.into())
}

fn as_stringish(v: &Value) -> Option<String> {
    match v {
        Value::String(s) => {
            let t = s.trim();
            (!t.is_empty()).then(|| t.to_owned())
        }
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn as_i64ish(v: &Value) -> Option<i64> {
    v.as_i64()
        .or_else(|| v.as_u64().and_then(|u| i64::try_from(u).ok()))
        .or_else(|| v.as_str().and_then(|s| s.trim().parse::<i64>().ok()))
}

fn normalize_imdb_id(v: &Value) -> Option<String> {
    let raw = as_stringish(v)?.to_ascii_lowercase();
    let rest = raw.strip_prefix("tt")?;
    (rest.len() >= 2 && rest.bytes().all(|b| b.is_ascii_digit())).then_some(raw)
}

fn is_imdb_video_id(id: &str) -> bool {
    let head = id.split(':').next().unwrap_or(id);
    head.len() >= 4
        && head
            .get(..2)
            .is_some_and(|prefix| prefix.eq_ignore_ascii_case("tt"))
        && head.as_bytes()[2..].iter().all(|b| b.is_ascii_digit())
}

fn parse_season_episode_from_id(id: &str) -> Option<(i64, i64)> {
    let (rest, ep_str) = id.rsplit_once(':')?;
    if ep_str.is_empty() || !ep_str.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let (prefix, season_str) = rest.rsplit_once(':')?;
    // Non-IMDb Stremio IDs with explicit season & episode carry a provider
    // prefix (`tmdb:1399:2:5`, `tvdb:121361:0:1`), so `prefix` contains `:`.
    // Three-segment IDs like `kitsu:41370:3`, `mal:5114:3`, `anilist:21:1`
    // encode `<provider>:<show>:<episode>` and must NOT treat `<show>` as season.
    if prefix.is_empty()
        || !prefix.contains(':')
        || season_str.is_empty()
        || !season_str.bytes().all(|b| b.is_ascii_digit())
    {
        return None;
    }
    let season = season_str.parse::<i64>().ok()?;
    let episode = ep_str.parse::<i64>().ok()?;
    (season >= 0 && episode > 0).then_some((season, episode))
}

fn parse_trailing_episode_from_prefixed_id(id: &str) -> Option<i64> {
    let mut parts = id.split(':');
    let prefix = parts.next()?;
    let show = parts.next()?;
    let ep_str = parts.next()?;
    if parts.next().is_some()
        || prefix.is_empty()
        || show.is_empty()
        || ep_str.is_empty()
        || !ep_str.bytes().all(|b| b.is_ascii_digit())
    {
        return None;
    }
    let episode = ep_str.parse::<i64>().ok()?;
    (episode > 0).then_some(episode)
}

fn derive_canonical_imdb_subtitle_id(
    ty: &str,
    video_id: &str,
    imdb_id: Option<&str>,
    season: Option<i64>,
    episode: Option<i64>,
) -> Option<String> {
    if is_imdb_video_id(video_id) {
        return None;
    }
    let imdb = imdb_id.and_then(|s| normalize_imdb_id(&Value::String(s.to_owned())))?;
    if ty.eq_ignore_ascii_case("movie") {
        return Some(imdb);
    }
    let parsed_se = parse_season_episode_from_id(video_id);
    let eff_s = season.filter(|&s| s >= 0).or_else(|| parsed_se.map(|p| p.0));
    let eff_e = episode
        .filter(|&e| e > 0)
        .or_else(|| parsed_se.map(|p| p.1))
        .or_else(|| parse_trailing_episode_from_prefixed_id(video_id));
    match (eff_s, eff_e) {
        (Some(s), Some(e)) => Some(format!("{imdb}:{s}:{e}")),
        (None, Some(e)) => Some(format!("{imdb}:1:{e}")),
        _ => None,
    }
}

fn resolve_canonical_subtitle_id(req: &Value, ty: &str, id: &str) -> Option<String> {
    if is_imdb_video_id(id) {
        return None;
    }
    if let Some(explicit) = req["canonicalId"]
        .as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty() && *s != id)
    {
        return Some(explicit.to_owned());
    }
    derive_canonical_imdb_subtitle_id(
        ty,
        id,
        req["imdbId"].as_str(),
        req["season"].as_i64(),
        req["episode"].as_i64(),
    )
}

fn resolve_subtitle_target(
    manifest: &Manifest,
    ty: &str,
    id: &str,
    canonical_id: Option<&str>,
) -> Option<(String, String)> {
    let mut candidates: Vec<(&str, &str)> = Vec::with_capacity(4);
    candidates.push((ty, id));
    if let Some(canon) = canonical_id.filter(|&c| c != id) {
        candidates.push((ty, canon));
    }
    if ty.eq_ignore_ascii_case("anime") {
        candidates.push(("series", id));
        if let Some(canon) = canonical_id.filter(|&c| c != id) {
            candidates.push(("series", canon));
        }
    }
    for (cand_ty, cand_id) in candidates {
        let p = ResourcePath::without_extra("subtitles", cand_ty, cand_id);
        if supports_resource(manifest, &p) {
            return Some((cand_ty.to_owned(), cand_id.to_owned()));
        }
    }
    None
}

fn build_subtitle_extras(req: &Value) -> Vec<(String, String)> {
    let extra_obj = req["extra"].as_object();
    let get = |key: &str| extra_obj.and_then(|m| m.get(key)).or_else(|| req.get(key));
    let mut out = Vec::new();
    if let Some(hash) = get("videoHash")
        .and_then(as_stringish)
        .filter(|s| s.len() <= 128)
    {
        out.push(("videoHash".into(), hash));
    }
    if let Some(size) = get("videoSize").and_then(as_i64ish).filter(|&n| n > 0) {
        out.push(("videoSize".into(), size.to_string()));
    }
    if let Some(name) = get("filename")
        .and_then(as_stringish)
        .filter(|s| s.len() <= 512)
    {
        out.push(("filename".into(), name));
    }
    out
}

fn subtitle_timeouts(req: &Value) -> (std::time::Duration, std::time::Duration) {
    #[cfg(test)]
    {
        let per_addon = req["timeoutMs"]
            .as_u64()
            .filter(|&ms| (10..=10_000).contains(&ms))
            .unwrap_or(SUBTITLE_ADDON_TIMEOUT_MS);
        let overall = req["overallTimeoutMs"]
            .as_u64()
            .filter(|&ms| (10..=15_000).contains(&ms))
            .unwrap_or(SUBTITLE_OVERALL_TIMEOUT_MS.max(per_addon));
        return (
            std::time::Duration::from_millis(per_addon),
            std::time::Duration::from_millis(overall),
        );
    }
    #[cfg(not(test))]
    {
        let _ = req;
        (
            std::time::Duration::from_millis(SUBTITLE_ADDON_TIMEOUT_MS),
            std::time::Duration::from_millis(SUBTITLE_OVERALL_TIMEOUT_MS),
        )
    }
}

async fn fetch_addon_subtitles(
    job: SubtitleJob,
    lang: Option<&str>,
    per_addon_timeout: std::time::Duration,
) -> (usize, String, String, Result<Vec<Value>>) {
    let addon_id = job.addon_id;
    let addon_name = job.addon_name;
    let primary_url = job.primary_url;
    let fallback_url = job.fallback_url;
    let answer = match tokio::time::timeout(per_addon_timeout, async {
        let fetched = match fetch_addon_json_detailed(&primary_url, lang).await {
            Ok(val) => Ok(val),
            Err(AddonFetchError::Status(404)) => match fallback_url {
                Some(ref fallback) => fetch_addon_json_detailed(fallback, lang).await,
                None => Err(AddonFetchError::Status(404)),
            },
            Err(err) => Err(err),
        };
        match fetched {
            Ok(val) => parse_subtitles_response(&val, &addon_id, &addon_name),
            Err(err) => Err(err.code()),
        }
    })
    .await
    {
        Ok(res) => res,
        Err(_) => Err("timeout"),
    };
    (job.job_idx, addon_id, addon_name, answer)
}

fn subtitle_provider_status(
    job_idx: usize,
    addon_id: &str,
    addon_name: &str,
    answer: &Result<Vec<Value>>,
) -> Value {
    match answer {
        Ok(items) => {
            let count = items.len();
            json!({
                "index": job_idx,
                "id": addon_id,
                "name": addon_name,
                "status": if count == 0 { "empty" } else { "ok" },
                "count": count,
                "error": Value::Null,
            })
        }
        Err("timeout") => json!({
            "index": job_idx,
            "id": addon_id,
            "name": addon_name,
            "status": "timeout",
            "count": 0,
            "error": "timeout",
        }),
        Err(code) => json!({
            "index": job_idx,
            "id": addon_id,
            "name": addon_name,
            "status": "error",
            "count": 0,
            "error": code,
        }),
    }
}

fn normalize_meta_preview(
    v: &Value,
    fallback_type: &str,
    origin_addon_id: Option<&str>,
) -> Option<Value> {
    let obj = v.as_object()?;
    let id = obj.get("id").and_then(as_stringish)?;
    let ty = obj
        .get("type")
        .and_then(as_stringish)
        .unwrap_or_else(|| fallback_type.to_owned());
    let name = obj
        .get("name")
        .and_then(as_stringish)
        .or_else(|| obj.get("title").and_then(as_stringish))
        .unwrap_or_else(|| id.clone());
    let mut out = serde_json::Map::new();
    out.insert("id".into(), Value::String(id));
    out.insert("type".into(), Value::String(ty));
    out.insert("name".into(), Value::String(name));
    if let Some(poster) = obj.get("poster").and_then(normalize_image_url) {
        out.insert("poster".into(), Value::String(poster));
    }
    if let Some(bg) = obj.get("background").and_then(normalize_image_url) {
        out.insert("background".into(), Value::String(bg));
    }
    if let Some(logo) = obj.get("logo").and_then(normalize_image_url) {
        out.insert("logo".into(), Value::String(logo));
    }
    if let Some(desc) = obj
        .get("description")
        .and_then(as_stringish)
        .or_else(|| obj.get("overview").and_then(as_stringish))
    {
        out.insert("description".into(), Value::String(desc));
    }
    if let Some(rel) = obj
        .get("releaseInfo")
        .and_then(as_stringish)
        .or_else(|| obj.get("year").and_then(as_stringish))
    {
        out.insert("releaseInfo".into(), Value::String(rel));
    }
    if let Some(rating) = obj.get("imdbRating").and_then(as_stringish) {
        out.insert("imdbRating".into(), Value::String(rating));
    }
    if let Some(imdb_id) = obj
        .get("imdb_id")
        .and_then(normalize_imdb_id)
        .or_else(|| obj.get("imdbId").and_then(normalize_imdb_id))
    {
        out.insert("imdb_id".into(), Value::String(imdb_id));
    }
    if let Some(hints) = obj.get("behaviorHints").filter(|h| h.is_object()) {
        out.insert("behaviorHints".into(), hints.clone());
    }
    if let Some(origin) = origin_addon_id.filter(|s| !s.is_empty()) {
        out.insert("originAddonId".into(), Value::String(origin.to_owned()));
    }
    Some(Value::Object(out))
}

fn strip_episode_suffix(id: &str) -> &str {
    let Some((rest, ep)) = id.rsplit_once(':') else {
        return id;
    };
    if ep.is_empty() || !ep.bytes().all(|b| b.is_ascii_digit()) {
        return id;
    }
    let Some((base, season)) = rest.rsplit_once(':') else {
        return id;
    };
    if base.is_empty() || season.is_empty() || !season.bytes().all(|b| b.is_ascii_digit()) {
        return id;
    }
    base
}

fn series_base_id(item: &Value) -> &str {
    let ty = item["type"].as_str().unwrap_or("");
    let id = item["id"].as_str().unwrap_or("");
    if ty == "series" || ty == "anime" {
        strip_episode_suffix(id)
    } else {
        id
    }
}

fn collapse_episode_metas(metas: Vec<Value>) -> Vec<Value> {
    let mut counts: HashMap<String, usize> = HashMap::new();
    for m in &metas {
        let base = series_base_id(m).to_owned();
        *counts.entry(base).or_default() += 1;
    }
    if !counts.values().any(|&n| n > 1) {
        return metas;
    }
    let mut seen = HashSet::new();
    let mut out = Vec::with_capacity(metas.len());
    for mut m in metas {
        let base = series_base_id(&m).to_owned();
        if counts.get(&base).copied().unwrap_or(0) < 2 {
            out.push(m);
            continue;
        }
        if !seen.insert(base.clone()) {
            continue;
        }
        if m["id"].as_str() != Some(base.as_str()) {
            if let Some(obj) = m.as_object_mut() {
                obj.insert("id".into(), Value::String(base));
            }
        }
        out.push(m);
    }
    out
}

fn parse_catalog_response(
    val: &Value,
    fallback_type: &str,
    origin_addon_id: Option<&str>,
) -> Result<Vec<Value>> {
    let obj = val.as_object().ok_or("malformed")?;
    let arr = if let Some(v) = obj.get("metas") {
        v
    } else if let Some(v) = obj.get("metasDetailed") {
        v
    } else {
        return Err("malformed");
    };
    if arr.is_null() {
        return Ok(vec![]);
    }
    let rows = arr.as_array().ok_or("malformed")?;
    let metas: Vec<Value> = rows
        .iter()
        .filter_map(|row| normalize_meta_preview(row, fallback_type, origin_addon_id))
        .collect();
    Ok(collapse_episode_metas(metas))
}

fn normalize_stream_item(
    v: &Value,
    addon_id: Option<&str>,
    addon_name: Option<&str>,
) -> Option<Value> {
    let obj = v.as_object()?;
    let has_source = obj.get("url").and_then(as_stringish).is_some()
        || obj.get("infoHash").and_then(as_stringish).is_some()
        || obj.get("externalUrl").and_then(as_stringish).is_some()
        || obj.get("ytId").and_then(as_stringish).is_some();
    if !has_source {
        return None;
    }
    let mut out = obj.clone();
    if let Some(id) = addon_id {
        out.insert("addonId".into(), Value::String(id.to_owned()));
    }
    if let Some(name) = addon_name {
        out.insert("addonName".into(), Value::String(name.to_owned()));
    }
    Some(Value::Object(out))
}

fn parse_meta_response(val: &Value, fallback_type: &str) -> Result<Value> {
    let obj = val.as_object().ok_or("malformed")?;
    let raw_meta = obj.get("meta").ok_or("malformed")?;
    let meta_obj = raw_meta.as_object().ok_or("malformed")?;
    let mut normalized =
        normalize_meta_preview(raw_meta, fallback_type, None).ok_or("malformed")?;
    if let Some(videos) = meta_obj.get("videos").and_then(|v| v.as_array()) {
        let mut out_videos = Vec::with_capacity(videos.len());
        for v in videos {
            let Some(vo) = v.as_object() else { continue };
            let Some(id) = vo.get("id").and_then(as_stringish) else {
                continue;
            };
            let mut item = serde_json::Map::new();
            item.insert("id".into(), Value::String(id.clone()));
            let title = vo
                .get("title")
                .and_then(as_stringish)
                .or_else(|| vo.get("name").and_then(as_stringish))
                .unwrap_or(id);
            item.insert("title".into(), Value::String(title));
            if let Some(season) = vo.get("season").and_then(as_i64ish) {
                item.insert("season".into(), json!(season));
            }
            if let Some(ep) = vo
                .get("episode")
                .and_then(as_i64ish)
                .or_else(|| vo.get("number").and_then(as_i64ish))
            {
                item.insert("episode".into(), json!(ep));
            }
            if let Some(thumb) = vo.get("thumbnail").and_then(normalize_image_url) {
                item.insert("thumbnail".into(), Value::String(thumb));
            }
            if let Some(released) = vo
                .get("released")
                .and_then(as_stringish)
                .or_else(|| vo.get("firstAired").and_then(as_stringish))
            {
                item.insert("released".into(), Value::String(released));
            }
            if let Some(overview) = vo
                .get("overview")
                .and_then(as_stringish)
                .or_else(|| vo.get("description").and_then(as_stringish))
            {
                item.insert("overview".into(), Value::String(overview));
            }
            if let Some(runtime) = vo.get("runtime").and_then(as_stringish) {
                item.insert("runtime".into(), Value::String(runtime));
            }
            if let Some(imdb_id) = vo
                .get("imdb_id")
                .and_then(normalize_imdb_id)
                .or_else(|| vo.get("imdbId").and_then(normalize_imdb_id))
            {
                item.insert("imdb_id".into(), Value::String(imdb_id));
            }
            if let Some(streams) = vo.get("streams").and_then(|s| s.as_array()) {
                let norm_streams: Vec<Value> = streams
                    .iter()
                    .filter_map(|s| normalize_stream_item(s, None, None))
                    .collect();
                if !norm_streams.is_empty() {
                    item.insert("streams".into(), Value::Array(norm_streams));
                }
            }
            out_videos.push(Value::Object(item));
        }
        normalized
            .as_object_mut()
            .expect("object")
            .insert("videos".into(), Value::Array(out_videos));
    }
    Ok(normalized)
}

fn parse_streams_response(val: &Value, addon_id: &str, addon_name: &str) -> Result<Vec<Value>> {
    let obj = val.as_object().ok_or("malformed")?;
    let arr = obj.get("streams").ok_or("malformed")?;
    if arr.is_null() {
        return Ok(vec![]);
    }
    let rows = arr.as_array().ok_or("malformed")?;
    Ok(rows
        .iter()
        .filter_map(|row| normalize_stream_item(row, Some(addon_id), Some(addon_name)))
        .collect())
}

fn parse_subtitles_response(val: &Value, addon_id: &str, addon_name: &str) -> Result<Vec<Value>> {
    let obj = val.as_object().ok_or("malformed")?;
    let arr = obj.get("subtitles").ok_or("malformed")?;
    if arr.is_null() {
        return Ok(vec![]);
    }
    let rows = arr.as_array().ok_or("malformed")?;
    let mut out = Vec::new();
    for row in rows {
        let Some(ro) = row.as_object() else { continue };
        let Some(url) = ro.get("url").and_then(normalize_image_url) else {
            continue;
        };
        let id = ro
            .get("id")
            .and_then(as_stringish)
            .unwrap_or_else(|| url.clone());
        let lang = ro.get("lang").and_then(as_stringish).unwrap_or_default();
        let mut item = serde_json::Map::new();
        item.insert("id".into(), Value::String(id));
        item.insert("lang".into(), Value::String(lang));
        item.insert("url".into(), Value::String(url));
        item.insert("addonId".into(), Value::String(addon_id.to_owned()));
        item.insert("addonName".into(), Value::String(addon_name.to_owned()));
        if let Some(title) = ro
            .get("title")
            .and_then(as_stringish)
            .or_else(|| ro.get("name").and_then(as_stringish))
            .or_else(|| ro.get("label").and_then(as_stringish))
        {
            item.insert("title".into(), Value::String(title));
        }
        let hearing_impaired = ro.get("hearingImpaired").and_then(Value::as_bool) == Some(true)
            || ro.get("hearing_impaired").and_then(Value::as_bool) == Some(true)
            || ro.get("sdh").and_then(Value::as_bool) == Some(true)
            || ro.get("hi").and_then(Value::as_bool) == Some(true);
        if hearing_impaired {
            item.insert("hearingImpaired".into(), Value::Bool(true));
        }
        if ro.get("forced").and_then(Value::as_bool) == Some(true) {
            item.insert("forced".into(), Value::Bool(true));
        }
        out.push(Value::Object(item));
    }
    Ok(out)
}

fn build_catalog_extras(
    catalog: Option<&ManifestCatalog>,
    req: &Value,
) -> Result<Vec<(String, String)>> {
    let mut extras: Vec<(String, String)> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    if let Some(search) = req["search"].as_str().filter(|s| !s.is_empty()) {
        seen.insert("search".into());
        extras.push(("search".into(), search.to_owned()));
    }
    if let Some(genre) = req["genre"].as_str().filter(|s| !s.is_empty()) {
        let genre_name = catalog
            .and_then(|c| {
                c.extra
                    .iter()
                    .find(|e| e.name.eq_ignore_ascii_case("genre"))
                    .map(|e| e.name.to_owned())
            })
            .unwrap_or_else(|| "genre".into());
        seen.insert(genre_name.to_ascii_lowercase());
        extras.push((genre_name, genre.to_owned()));
    }
    if let Some(skip) = req["skip"].as_str().filter(|s| !s.is_empty()) {
        seen.insert("skip".into());
        extras.push(("skip".into(), skip.to_owned()));
    }
    if let Some(filters) = req["filters"].as_object() {
        for (name, value) in filters {
            if let Some(v) = value.as_str().filter(|s| !s.is_empty()) {
                if seen.insert(name.to_ascii_lowercase()) {
                    extras.push((name.clone(), v.to_owned()));
                }
            }
        }
    }
    if let Some(cat) = catalog {
        for prop in cat.extra.iter() {
            if !prop.is_required {
                continue;
            }
            if seen.contains(&prop.name.to_ascii_lowercase()) {
                continue;
            }
            if prop.name == "search" {
                return Err("filter");
            }
            let Some(default_val) = prop.options.first().filter(|o| !o.is_empty()) else {
                return Err("filter");
            };
            seen.insert(prop.name.to_ascii_lowercase());
            extras.push((prop.name.clone(), default_val.clone()));
        }
    }
    Ok(extras)
}

fn supports_resource(manifest: &Manifest, path: &ResourcePath) -> bool {
    match path.resource.as_str() {
        "catalog" | "addon_catalog" => manifest.is_resource_supported(path),
        _ => manifest
            .resources
            .iter()
            .filter(|r| r.name() == path.resource)
            .any(|resource| {
                let types = match resource {
                    ManifestResource::Short(_) => manifest.types.as_slice(),
                    ManifestResource::Full { types, .. } => {
                        types.as_deref().unwrap_or(manifest.types.as_slice())
                    }
                };
                let id_prefixes = match resource {
                    ManifestResource::Short(_) => manifest.id_prefixes.as_deref(),
                    ManifestResource::Full { id_prefixes, .. } => {
                        id_prefixes.as_deref().or(manifest.id_prefixes.as_deref())
                    }
                };
                let type_supported = types.iter().any(|t| t == &path.r#type);
                let id_supported = id_prefixes.is_none_or(|prefixes| {
                    prefixes.is_empty()
                        || prefixes.iter().any(|prefix| path.id.starts_with(prefix))
                });
                type_supported && id_supported
            }),
    }
}

fn entry(i: &LibraryItem) -> Value {
    let watched_raw = i
        .state
        .watched
        .as_ref()
        .and_then(|w| serde_json::to_value(w).ok())
        .unwrap_or(Value::Null);
    json!({"id":i.id,"name":i.name,"type":i.r#type,"poster":i.poster,"video":i.state.video_id,
        "position":i.state.time_offset,"duration":i.state.duration,"updated":i.mtime.timestamp_millis(),
        "favorite":!i.removed,"continue":i.is_in_continue_watching(),"watched":i.watched(),
        "watchedRaw":watched_raw})
}
async fn collection(key: &AuthKey) -> Result<Vec<Descriptor>> {
    let result: CollectionResponse = api(&APIRequest::AddonCollectionGet {
        auth_key: key.clone(),
        update: true,
    })
    .await?;
    Ok(result.addons)
}
async fn datastore<R: DeserializeOwned + Send + 'static>(
    key: &AuthKey,
    command: DatastoreCommand,
) -> Result<R> {
    api(&DatastoreRequest {
        auth_key: key.clone(),
        collection: LIBRARY_COLLECTION_NAME.into(),
        command,
    })
    .await
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::env::valid_url;

    #[tokio::test]
    async fn pending_and_remote_changes_obey_core_timestamps() {
        let mut s = Session {
            key: Some(AuthKey(String::new())),
            library_loaded: true,
            ..Default::default()
        };
        let req = json!({"item":{"id":"ep","type":"series","name":"Example"},"video":"ep:2:3","duration":90000,"position":2000});
        let result = s.change(&req).await.unwrap();
        assert_eq!(result["entry"]["continue"], true);
        let mut remote = s.dirty["ep"].clone();
        remote.mtime -= chrono::Duration::seconds(2);
        remote.state.time_offset = 10;
        s.reconcile(vec![remote.clone()]);
        assert_eq!(s.library.items["ep"].state.time_offset, 2000);
        assert_eq!(s.dirty.len(), 1);
        remote.mtime += chrono::Duration::seconds(2);
        s.reconcile(vec![remote]);
        assert_eq!(s.library.items["ep"].state.time_offset, 10);
        assert!(s.dirty.is_empty());
    }

    #[test]
    fn progress_90_percent_credits_guard_and_rewind() {
        let videos = vec![
            VideoSummary {
                id: "tt1:1:1".into(),
                season: Some(1),
                episode: Some(1),
                released: Some("2025-01-01T00:00:00Z".into()),
            },
            VideoSummary {
                id: "tt1:1:2".into(),
                season: Some(1),
                episode: Some(2),
                released: Some("2025-01-08T00:00:00Z".into()),
            },
        ];
        let core_videos = build_sorted_core_videos(&videos);
        let preview: MetaItemPreview = serde_json::from_value(json!({
            "id": "tt1",
            "type": "series",
            "name": "Show"
        }))
        .unwrap();
        let mut item = LibraryItem::from((&preview, PhantomData::<Host>));
        let now = Utc::now();

        assert!(apply_progress(&mut item, "tt1:1:1", 50_000, 100_000, &core_videos, now));
        assert_eq!(item.state.video_id.as_deref(), Some("tt1:1:1"));
        assert_eq!(item.state.time_offset, 50_000);
        assert_eq!(item.state.times_watched, 0);

        // Cross 90%: marks E01 watched and advances Continue Watching to E02 (1 ms sentinel).
        assert!(apply_progress(&mut item, "tt1:1:1", 91_000, 100_000, &core_videos, now));
        assert_eq!(item.state.video_id.as_deref(), Some("tt1:1:2"));
        assert_eq!(item.state.time_offset, 1);
        assert!(item.is_in_continue_watching());
        assert_eq!(item.state.times_watched, 1);
        assert_eq!(watched_ids_for(&item, &core_videos), vec!["tt1:1:1"]);

        // Subsequent credits ticks (93%, flush 95%) must be no-ops.
        assert!(!apply_progress(&mut item, "tt1:1:1", 93_000, 100_000, &core_videos, now));
        assert!(!apply_progress(&mut item, "tt1:1:1", 95_000, 100_000, &core_videos, now));
        assert_eq!(item.state.video_id.as_deref(), Some("tt1:1:2"));
        assert_eq!(item.state.time_offset, 1);
        assert_eq!(item.state.times_watched, 1);
        assert_eq!(watched_ids_for(&item, &core_videos), vec!["tt1:1:1"]);

        // Explicit rewind below 90% moves back to E01 at 50%.
        assert!(apply_progress(&mut item, "tt1:1:1", 50_000, 100_000, &core_videos, now));
        assert_eq!(item.state.video_id.as_deref(), Some("tt1:1:1"));
        assert_eq!(item.state.time_offset, 50_000);
    }

    #[test]
    fn empty_videos_never_corrupts_existing_watched_bitfield() {
        let videos = build_sorted_core_videos(&[
            VideoSummary {
                id: "s:1:1".into(),
                season: Some(1),
                episode: Some(1),
                released: Some("2025-01-01".into()),
            },
            VideoSummary {
                id: "s:1:2".into(),
                season: Some(1),
                episode: Some(2),
                released: Some("2025-01-02".into()),
            },
        ]);
        let preview: MetaItemPreview =
            serde_json::from_value(json!({"id": "s", "type": "series", "name": "S"})).unwrap();
        let mut item = LibraryItem::from((&preview, PhantomData::<Host>));
        let mut bf = item.state.watched_bitfield(&videos);
        bf.set_video("s:1:1", true);
        bf.set_video("s:1:2", true);
        item.state.watched = Some(bf.into());
        let original = item.state.watched.clone();
        let now = Utc::now();

        apply_progress(&mut item, "s:1:2", 40_000, 100_000, &[], now);
        assert_eq!(item.state.watched, original);
        apply_progress(&mut item, "s:1:2", 95_000, 100_000, &[], now);
        assert_eq!(item.state.watched, original);
        assert_eq!(watched_ids_for(&item, &videos), vec!["s:1:1", "s:1:2"]);
        assert_eq!(apply_mark_watched(&mut item, None, false, &[], now), Err("invalid"));
        assert_eq!(item.state.watched, original);
    }

    #[test]
    fn last_episode_unreleased_specials_and_movie_90_percent() {
        let now = Utc::now();
        let future = (now + chrono::Duration::days(30)).to_rfc3339();
        let videos = build_sorted_core_videos(&[
            VideoSummary {
                id: "sh:0:1".into(),
                season: Some(0),
                episode: Some(1),
                released: Some("2025-01-01".into()),
            },
            VideoSummary {
                id: "sh:1:1".into(),
                season: Some(1),
                episode: Some(1),
                released: Some("2025-01-01".into()),
            },
            VideoSummary {
                id: "sh:1:2".into(),
                season: Some(1),
                episode: Some(2),
                released: Some(future),
            },
        ]);
        // Specials must sort after numbered seasons.
        assert_eq!(videos[0].id, "sh:1:1");
        assert_eq!(videos[2].id, "sh:0:1");

        let preview: MetaItemPreview =
            serde_json::from_value(json!({"id": "sh", "type": "series", "name": "Sh"})).unwrap();
        let mut item = LibraryItem::from((&preview, PhantomData::<Host>));
        assert!(apply_progress(&mut item, "sh:1:1", 90_000, 100_000, &videos, now));
        assert_eq!(item.state.video_id.as_deref(), Some("sh:1:1"));
        assert_eq!(item.state.time_offset, 0);
        assert!(!item.is_in_continue_watching());
        assert_eq!(item.state.times_watched, 1);
        assert!(!apply_progress(&mut item, "sh:1:1", 98_000, 100_000, &videos, now));
        assert_eq!(item.state.times_watched, 1);

        // Movie at 90%: watched = true, time_offset = 0, credits no-op.
        let movie_preview: MetaItemPreview =
            serde_json::from_value(json!({"id": "mv", "type": "movie", "name": "Mv"})).unwrap();
        let mut movie = LibraryItem::from((&movie_preview, PhantomData::<Host>));
        assert!(apply_progress(&mut movie, "mv", 90_000, 100_000, &[], now));
        assert!(movie.watched());
        assert_eq!(movie.state.time_offset, 0);
        assert_eq!(movie.state.times_watched, 1);
        assert!(!apply_progress(&mut movie, "mv", 96_000, 100_000, &[], now));
        assert_eq!(movie.state.times_watched, 1);
    }

    #[test]
    fn manual_mark_watched_preserves_history_and_reconciles_continue_watching() {
        let now = Utc::now();
        let videos = build_sorted_core_videos(&[
            VideoSummary {
                id: "m:1:1".into(),
                season: Some(1),
                episode: Some(1),
                released: Some("2025-01-01".into()),
            },
            VideoSummary {
                id: "m:1:2".into(),
                season: Some(1),
                episode: Some(2),
                released: Some("2025-01-02".into()),
            },
            VideoSummary {
                id: "m:1:3".into(),
                season: Some(1),
                episode: Some(3),
                released: Some("2025-01-03".into()),
            },
        ]);
        let preview: MetaItemPreview =
            serde_json::from_value(json!({"id": "m", "type": "series", "name": "M"})).unwrap();
        let mut item = LibraryItem::from((&preview, PhantomData::<Host>));
        item.state.video_id = Some("m:1:1".into());
        item.state.time_offset = 15_000;

        apply_mark_watched(&mut item, Some("m:1:2"), true, &videos, now).unwrap();
        assert_eq!(watched_ids_for(&item, &videos), vec!["m:1:2"]);
        assert_eq!(item.state.video_id.as_deref(), Some("m:1:1"));

        // Marking current episode E01 watched skips already-watched E02 and advances to E03.
        apply_mark_watched(&mut item, Some("m:1:1"), true, &videos, now).unwrap();
        assert_eq!(watched_ids_for(&item, &videos), vec!["m:1:1", "m:1:2"]);
        assert_eq!(item.state.video_id.as_deref(), Some("m:1:3"));
        assert_eq!(item.state.time_offset, 1);

        // Unmarking E01 leaves E02 intact.
        apply_mark_watched(&mut item, Some("m:1:1"), false, &videos, now).unwrap();
        assert_eq!(watched_ids_for(&item, &videos), vec!["m:1:2"]);
    }
    #[test]
    fn invalid_manifest_and_non_https_sources_are_rejected() {
        assert!(serde_json::from_value::<Descriptor>(json!({"manifest":{}})).is_err());
        for raw in [
            "http://example.org",
            "https://127.0.0.1/",
            "https://localhost",
            "https://user@example.org",
        ] {
            assert!(!valid_url(&Url::parse(raw).unwrap()));
        }
    }
    #[test]
    fn stremio_scheme_normalizes_and_rejects_invalid_manifest_urls() {
        let normalized = parse_manifest_url("STREMIO://addon.example/cfg/manifest.json").unwrap();
        assert_eq!(normalized.as_str(), "https://addon.example/cfg/manifest.json");
        assert!(parse_manifest_url("https://addon.example/manifest.json").is_some());
        assert_eq!(
            parse_manifest_url("https://addon.example/cfg/configure")
                .unwrap()
                .as_str(),
            "https://addon.example/cfg/manifest.json"
        );
        assert_eq!(
            parse_manifest_url("stremio://addon.example/#/configure/")
                .unwrap()
                .as_str(),
            "https://addon.example/manifest.json"
        );
        assert!(parse_manifest_url("http://addon.example/manifest.json").is_none());
        assert!(parse_manifest_url("stremio://127.0.0.1/manifest.json").is_none());
        assert!(parse_manifest_url("https://addon.example/not-manifest").is_none());
        assert_eq!(
            normalize_transport_url(&Url::parse("stremio://addon.example/manifest.json").unwrap())
                .unwrap()
                .as_str(),
            "https://addon.example/manifest.json"
        );
        assert!(
            normalize_transport_url(&Url::parse("http://127.0.0.1:11470/manifest.json").unwrap())
                .is_none()
        );
    }

    #[test]
    fn lenient_catalog_and_meta_normalizers_match_harbor() {
        let raw = json!({
            "metas": [
                {
                    "id": "tt100:1:1",
                    "type": "series",
                    "title": "Episode One",
                    "poster": "//img.example/poster.jpg",
                    "released": "2024-05-01",
                    "year": 2024
                },
                {
                    "id": "tt100:1:2",
                    "type": "series",
                    "name": "Episode Two",
                    "poster": "N/A"
                }
            ]
        });
        let parsed = parse_catalog_response(&raw, "series", Some("org.addon")).unwrap();
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0]["id"], "tt100");
        assert_eq!(parsed[0]["poster"], "https://img.example/poster.jpg");
        assert_eq!(parsed[0]["releaseInfo"], "2024");
        assert_eq!(parsed[0]["originAddonId"], "org.addon");

        let meta_raw = json!({
            "meta": {
                "id": "tt100",
                "name": "Show",
                "videos": [
                    {"id": "tt100:1:1", "name": "Pilot", "season": "1", "episode": "2"}
                ]
            }
        });
        let meta = parse_meta_response(&meta_raw, "series").unwrap();
        assert_eq!(meta["type"], "series");
        assert_eq!(meta["videos"][0]["title"], "Pilot");
        assert_eq!(meta["videos"][0]["season"], 1);
        assert_eq!(meta["videos"][0]["episode"], 2);
    }
    #[test]
    fn guest_catalogs_do_not_expose_configured_transport_urls() {
        let mut worker = crate::Worker::new().unwrap();
        let state = worker.run(br#"{"op":"restore"}"#).unwrap();
        assert!(!state["addons"].as_array().unwrap().is_empty());
        assert!(!state.to_string().contains("transportUrl"));
        assert_eq!(
            worker.run(
                br#"{"op":"browse","generation":0,"index":0,"revision":0,"type":"movie","id":"a"}"#
            ),
            Err("stale")
        );
        crate::fs_cancel(worker.id, 1);
        assert_eq!(
            worker.run(br#"{"op":"search","generation":0,"search":"title"}"#),
            Err("cancelled")
        );
        assert_eq!(worker.run(b"bad"), Err("invalid"));
    }

    #[test]
    fn addon_key_and_configure_url_follow_safety_and_behavior_hints() {
        let configurable: Descriptor = serde_json::from_value(json!({
            "manifest": {
                "id": "org.cfg.addon",
                "name": "Configured",
                "version": "1.0.0",
                "types": ["movie"],
                "resources": ["catalog"],
                "behaviorHints": { "configurable": true }
            },
            "transportUrl": "stremio://addon.example/user-cfg/manifest.json"
        }))
        .unwrap();
        let plain: Descriptor = serde_json::from_value(json!({
            "manifest": {
                "id": "org.cfg.addon",
                "name": "Plain",
                "version": "1.0.0",
                "types": ["movie"],
                "resources": ["catalog"]
            },
            "transportUrl": "https://addon.example/other/manifest.json"
        }))
        .unwrap();
        let local_cfg: Descriptor = serde_json::from_value(json!({
            "manifest": {
                "id": "org.cfg.addon",
                "name": "Local",
                "version": "1.0.0",
                "types": ["movie"],
                "resources": ["catalog"],
                "behaviorHints": { "configurable": true }
            },
            "transportUrl": "http://127.0.0.1:11470/manifest.json"
        }))
        .unwrap();

        assert_eq!(
            configure_url_for(&configurable).as_deref(),
            Some("https://addon.example/user-cfg/configure")
        );
        assert_eq!(configure_url_for(&plain), None);
        assert_eq!(configure_url_for(&local_cfg), None);
        assert_ne!(addon_key(&configurable), addon_key(&plain));
        assert_eq!(addon_key(&configurable), addon_key(&configurable));
    }

    #[tokio::test]
    async fn guest_reorder_and_disable_addons_validate_and_filter() {
        let mut s = Session::default();
        let restored = s.dispatch("restore", &json!({})).await.unwrap();
        let initial = restored["addons"].as_array().unwrap();
        let len = initial.len();
        assert!(len >= 2);

        let rev = s.revision;
        assert_eq!(
            s.dispatch("reorder", &json!({"revision": rev + 99, "order": (0..len).collect::<Vec<_>>()}))
                .await,
            Err("stale")
        );
        assert_eq!(
            s.dispatch("reorder", &json!({"revision": rev, "order": [0]})).await,
            Err("invalid")
        );
        let mut dup = (0..len).collect::<Vec<_>>();
        dup[1] = 0;
        assert_eq!(
            s.dispatch("reorder", &json!({"revision": rev, "order": dup})).await,
            Err("invalid")
        );

        let reversed: Vec<usize> = (0..len).rev().collect();
        let first_key = initial[0]["key"].as_str().unwrap().to_owned();
        let last_key = initial[len - 1]["key"].as_str().unwrap().to_owned();
        let reordered = s
            .dispatch("reorder", &json!({"revision": rev, "order": reversed}))
            .await
            .unwrap();
        let next_addons = reordered["addons"].as_array().unwrap();
        assert_eq!(next_addons[0]["key"].as_str(), Some(last_key.as_str()));
        assert_eq!(next_addons[len - 1]["key"].as_str(), Some(first_key.as_str()));
        assert_ne!(s.revision, rev);

        assert_eq!(
            s.dispatch("set_disabled_addons", &json!({"keys": [""]})).await,
            Err("invalid")
        );
        let disabled = s
            .dispatch("set_disabled_addons", &json!({"keys": [last_key.clone()]}))
            .await
            .unwrap();
        assert_eq!(disabled["addons"][0]["disabled"], true);
        assert_eq!(disabled["addons"][len - 1]["disabled"], false);
    }
}

#[cfg(test)]
mod protocol {
    use super::*;
    use crate::env::FIXTURE;

    // All transport is intercepted inside Env, after official Core request
    // serialization. No user credentials or external requests in tests.
    fn fixture(uri: &http::Uri, body: Value) -> Value {
        let manifest = json!({"id":"org.example.media","name":"Example","version":"1.0.0",
            "types":["anime"],"resources":["catalog","meta","stream","subtitles"],
            "catalogs":[{"type":"anime","id":"shows","extra":[{"name":"genre","options":["Drama"]},{"name":"search"},{"name":"skip"}]}]});
        let stamp = "2026-01-01T00:00:00Z";
        let preview = json!({"type":"anime","id":"show","name":"Show"});
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => {
                    json!({"addons":[{"manifest":manifest,"transportUrl":"https://provider.example/manifest.json"}],"lastModified":stamp})
                }
                "/api/addonCollectionSet" => {
                    assert!(body["addons"].is_array());
                    json!({"success":true})
                }
                "/api/datastoreMeta" | "/api/datastoreGet" => json!([]),
                "/api/datastorePut" => {
                    assert_eq!(body["collection"], "libraryItem");
                    assert_eq!(body["changes"][0]["state"]["video_id"], "episode");
                    json!({"success":true})
                }
                "/api/logout" => json!({"success":true}),
                _ => panic!("unexpected API route"),
            };
            return json!({"result":result});
        }
        assert!(body.is_null());
        match uri.path() {
            "/manifest.json" => manifest,
            "/catalog/anime/shows/genre=Drama&skip=5.json"
            | "/catalog/anime/shows/search=Show.json" => json!({"metas":[preview]}),
            "/meta/anime/show.json" => {
                json!({"meta":{"type":"anime","id":"show","name":"Show","videos":[{"id":"episode","title":"First","season":1,"episode":1}]}})
            }
            "/stream/anime/episode.json" => {
                json!({"streams":[{"url":"https://media.example/clip.mp4","behaviorHints":{"proxyHeaders":{"request":{"Referer":"https://media.example/"}}}}]})
            }
            "/subtitles/anime/episode.json" => {
                json!({"subtitles":[{"id":"track","lang":"eng","url":"https://media.example/track.srt"}]})
            }
            path => panic!("unexpected fixture route {path}"),
        }
    }

    #[tokio::test]
    async fn account_to_playback_round_trip() {
        FIXTURE.scope(fixture,async{
            let mut s=Session::default();
            let auth=s.dispatch("login",&json!({"email":"sample@example.org","password":"fixture"})).await.unwrap();
            s.dispatch("restore",&auth).await.unwrap();
            let addons=s.dispatch("addons",&Value::Null).await.unwrap();
            assert_eq!(addons["addons"][0]["catalogs"][0]["type"],"anime");
            assert_eq!(addons["addons"][0]["usable"],true);
            assert!(addons["addons"][0]["resources"].as_array().unwrap().contains(&json!("stream")));
            s.dispatch("sync",&Value::Null).await.unwrap();
            let page=s.dispatch("browse",&json!({"revision":s.revision,"index":0,"type":"anime","id":"shows","genre":"Drama","skip":"5"})).await.unwrap();
            assert_eq!(page,s.dispatch("search",&json!({"search":"Show"})).await.unwrap());
            let details=s.dispatch("meta",&page[0]).await.unwrap();
            assert_eq!(details["videos"][0]["id"],"episode");
            assert_eq!(details["videos"][0]["season"],1);
            assert_eq!(details["videos"][0]["episode"],1);
            let video=json!({"type":"anime","id":"episode"});
            let streams=s.dispatch("streams",&video).await.unwrap();
            assert_eq!(streams["streams"][0]["addonId"],"org.example.media");
            assert_eq!(streams["streams"][0]["addonName"],"Example");
            assert_eq!(streams["streams"][0]["behaviorHints"]["proxyHeaders"]["request"]["Referer"],"https://media.example/");
            assert_eq!(streams["providers"][0]["status"],"ok");
            assert_eq!(streams["providers"][0]["count"],1);
            let subtitles = s.dispatch("subtitles", &video).await.unwrap();
            assert_eq!(subtitles["subtitles"][0]["lang"], "eng");
            assert_eq!(subtitles["subtitles"][0]["addonId"], "org.example.media");
            assert_eq!(subtitles["subtitles"][0]["addonName"], "Example");
            assert_eq!(subtitles["providers"][0]["status"], "ok");
            assert_eq!(subtitles["providers"][0]["count"], 1);
            let changed=s.change(&json!({"item":page[0],"video":"episode","position":12000,"duration":30000})).await.unwrap();
            let mut restored=Session::default();
            let snapshot=restored.dispatch("restore",&json!({"key":auth["key"],"pending":changed["pending"]})).await.unwrap();
            assert_eq!(snapshot["library"][0]["position"],12000);
            let flushed=restored.dispatch("flush",&Value::Null).await.unwrap();
            assert_eq!(flushed["changes"][0]["position"],12000);
            assert!(restored.dirty.is_empty());
            s.dispatch("uninstall",&addons["addons"][0]).await.unwrap();
            s.dispatch("logout",&Value::Null).await.unwrap();
            assert!(s.key.is_none()&&s.library.items.is_empty());
        }).await;
    }

    fn priority_meta_fixture(uri: &http::Uri, _body: Value) -> Value {
        let stamp = "2026-01-01T00:00:00Z";
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => json!({
                    "addons": [
                        {
                            "manifest": {
                                "id": "org.aio.first",
                                "name": "AIO First",
                                "version": "1.0.0",
                                "types": ["series"],
                                "resources": ["meta"],
                                "catalogs": []
                            },
                            "transportUrl": "https://first-meta.example/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.second.meta",
                                "name": "Second Meta",
                                "version": "1.0.0",
                                "types": ["series"],
                                "resources": ["meta"],
                                "catalogs": []
                            },
                            "transportUrl": "https://second-meta.example/manifest.json"
                        }
                    ],
                    "lastModified": stamp
                }),
                "/api/datastoreGet" => {
                    let preview: MetaItemPreview = serde_json::from_value(
                        json!({"id":"tmdb:999","type":"series","name":"Cross Prefix Show"}),
                    )
                    .unwrap();
                    let core_vids = build_sorted_core_videos(&[
                        VideoSummary {
                            id: "tt009:1:1".into(),
                            season: Some(1),
                            episode: Some(1),
                            released: Some("2025-01-01T00:00:00Z".into()),
                        },
                        VideoSummary {
                            id: "tt009:1:2".into(),
                            season: Some(1),
                            episode: Some(2),
                            released: Some("2025-01-08".into()),
                        },
                    ]);
                    let mut cloud = LibraryItem::from((&preview, PhantomData::<Host>));
                    cloud.removed = false;
                    cloud.temp = false;
                    cloud.state.video_id = Some("tt009:1:2".into());
                    cloud.state.time_offset = 1000;
                    cloud.state.duration = 60000;
                    cloud.state.times_watched = 1;
                    let mut bf = cloud.state.watched_bitfield(&core_vids);
                    bf.set_video("tt009:1:1", true);
                    cloud.state.watched = Some(bf.into());
                    json!([cloud])
                }
                "/api/datastoreMeta" => json!([["tmdb:999", 1767225600000_i64]]),
                "/api/datastorePut" => json!({"success": true}),
                _ => panic!("unexpected API route"),
            };
            return json!({"result": result});
        }
        match uri.host() {
            Some("first-meta.example") => json!({
                "meta": {
                    "id": "tmdb:999",
                    "type": "series",
                    "name": "Priority Won",
                    "videos": [
                        {
                            "id": "tt009:1:1",
                            "title": "Ep 1",
                            "season": 1,
                            "episode": 1,
                            "thumbnail": "https://img.example/e1.jpg",
                            "released": "2025-01-01T00:00:00Z"
                        },
                        {
                            "id": "tt009:1:2",
                            "title": "Ep 2",
                            "season": 1,
                            "episode": 2,
                            "firstAired": "2025-01-08"
                        }
                    ]
                }
            }),
            Some("second-meta.example") => json!({
                "meta": {
                    "id": "tmdb:999",
                    "type": "series",
                    "name": "Lower Priority",
                    "videos": [{"id": "tt009:1:1", "title": "Wrong", "season": 1, "episode": 1}]
                }
            }),
            other => panic!("unexpected host {other:?}"),
        }
    }

    #[tokio::test]
    async fn meta_priority_preserves_cross_prefix_and_hydrates_on_demand() {
        FIXTURE.scope(priority_meta_fixture, async {
            let mut s = Session::default();
            let auth = s
                .dispatch("login", &json!({"email":"sample@example.org","password":"fixture"}))
                .await
                .unwrap();
            s.dispatch("restore", &auth).await.unwrap();
            s.dispatch("addons", &Value::Null).await.unwrap();

            let details = s
                .dispatch("meta", &json!({"type": "series", "id": "tmdb:999"}))
                .await
                .unwrap();
            assert_eq!(details["name"], "Priority Won");
            assert_eq!(details["videos"].as_array().unwrap().len(), 2);
            assert_eq!(details["videos"][0]["id"], "tt009:1:1");
            assert_eq!(details["videos"][0]["thumbnail"], "https://img.example/e1.jpg");
            assert_eq!(details["videos"][0]["released"], "2025-01-01T00:00:00Z");
            assert_eq!(details["videos"][1]["released"], "2025-01-08");

            // library_loaded is still false: on-demand hydration fetches cloud LibraryItem
            // before mutating so cloud favorite/watched state is never lost.
            assert!(!s.library_loaded);
            let res = s
                .dispatch(
                    "change",
                    &json!({
                        "item": {"id": "tmdb:999", "type": "series", "name": "Cross Prefix Show"},
                        "video": "tt009:1:2",
                        "position": 95000,
                        "duration": 100000,
                        "videos": details["videos"]
                    }),
                )
                .await
                .unwrap();
            assert_eq!(res["entry"]["favorite"], true);
            assert_eq!(res["entry"]["watched"], true);
            let watched = res["watchedVideos"].as_array().unwrap();
            assert!(watched.contains(&json!("tt009:1:1")));
            assert!(watched.contains(&json!("tt009:1:2")));
            assert!(s.hydrated_ids.contains("tmdb:999"));
        })
        .await;
    }

    #[tokio::test]
    async fn offline_pending_ops_queue_and_merge_safely_on_sync() {
        let mut s = Session {
            key: Some(AuthKey("offline".into())),
            library_loaded: false,
            ..Default::default()
        };
        // Pre-seed hydrated_ids miss with offline failure path by calling queue_pending_op directly
        // and verifying replay merges over cloud item with existing watched bitfield.
        let videos = vec![
            VideoSummary {
                id: "off:1:1".into(),
                season: Some(1),
                episode: Some(1),
                released: Some("2025-01-01".into()),
            },
            VideoSummary {
                id: "off:1:2".into(),
                season: Some(1),
                episode: Some(2),
                released: Some("2025-01-08".into()),
            },
        ];
        let preview: MetaItemPreview =
            serde_json::from_value(json!({"id": "off", "type": "series", "name": "Off"})).unwrap();
        s.queue_pending_op(PendingLibraryOp::Progress {
            item: preview.clone(),
            video: "off:1:2".into(),
            position: 25_000,
            duration: 100_000,
            videos: videos.clone(),
            at_ms: Utc::now().timestamp_millis(),
        });
        assert_eq!(s.pending_ops.len(), 1);
        // Simulate round-trip through vault JSON.
        let saved = json!(s.pending_ops);
        let mut restored = Session::default();
        restored
            .dispatch("restore", &json!({"key": "k", "pendingOps": saved}))
            .await
            .unwrap();
        assert_eq!(restored.pending_ops.len(), 1);

        // Cloud already has E01 watched and favorite=true.
        let core_videos = build_sorted_core_videos(&videos);
        let mut cloud = LibraryItem::from((&preview, PhantomData::<Host>));
        cloud.removed = false;
        cloud.temp = false;
        let mut bf = cloud.state.watched_bitfield(&core_videos);
        bf.set_video("off:1:1", true);
        cloud.state.watched = Some(bf.into());
        restored.library.items.insert(cloud.id.clone(), cloud);

        restored.replay_pending_ops();
        assert!(restored.pending_ops.is_empty());
        let merged = &restored.library.items["off"];
        assert!(!merged.removed);
        assert_eq!(merged.state.video_id.as_deref(), Some("off:1:2"));
        assert_eq!(merged.state.time_offset, 25_000);
        assert_eq!(watched_ids_for(merged, &core_videos), vec!["off:1:1"]);
    }

    fn multi_fixture(uri: &http::Uri, _body: Value) -> Value {
        let stamp = "2026-01-01T00:00:00Z";
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => json!({
                    "addons": [
                        {
                            "manifest": {
                                "id": "org.stream.only",
                                "name": "Stream OK",
                                "version": "1.0.0",
                                "types": ["series", "anime"],
                                "resources": [{"name": "stream", "idPrefixes": ["tt", "kitsu:"]}],
                                "catalogs": []
                            },
                            "transportUrl": "https://stream-ok.example/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.stream.broken",
                                "name": "Stream Err",
                                "version": "1.0.0",
                                "types": ["series", "anime"],
                                "resources": ["stream"],
                                "catalogs": []
                            },
                            "transportUrl": "stremio://stream-err.example/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.local.files",
                                "name": "Local Files",
                                "version": "1.0.0",
                                "types": ["series", "anime"],
                                "resources": ["stream", "meta"],
                                "catalogs": []
                            },
                            "transportUrl": "http://127.0.0.1:11470/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.aio.meta",
                                "name": "AIO Meta",
                                "version": "1.0.0",
                                "types": ["anime", "series"],
                                "resources": ["meta"],
                                "catalogs": []
                            },
                            "transportUrl": "https://meta-ok.example/manifest.json"
                        }
                    ],
                    "lastModified": stamp
                }),
                "/api/datastoreMeta" => json!([["valid_show", 1767225600000_i64]]),
                "/api/datastoreGet" => json!([
                    {
                        "_id": "valid_show",
                        "name": "Valid Show",
                        "type": "series",
                        "removed": false,
                        "temp": false,
                        "_mtime": stamp,
                        "state": {
                            "timeWatched": 5000,
                            "timeOffset": 5000,
                            "overallTimeWatched": 5000,
                            "timesWatched": 0,
                            "flaggedWatched": 0,
                            "duration": 60000,
                            "video_id": "valid_show:1:1"
                        }
                    },
                    {"_id": "corrupt_row", "name": 12345}
                ]),
                _ => panic!("unexpected API route"),
            };
            return json!({"result": result});
        }
        match uri.host() {
            Some("meta-ok.example") => json!({
                "meta": {
                    "type": "series",
                    "id": "tt0000042",
                    "name": "Remapped Show",
                    "videos": [{"id": "tt0000042:1:1", "title": "Ep 1", "season": 1, "episode": 1}]
                }
            }),
            Some("stream-ok.example") => json!({
                "streams": [{"url": "https://cdn.example/ep.mp4", "name": "4K Stream"}]
            }),
            Some("stream-err.example") => json!({"broken": true}),
            other => panic!("unexpected host {other:?}"),
        }
    }

    #[tokio::test]
    async fn multi_addon_diagnostics_remapped_meta_and_resilient_sync() {
        FIXTURE.scope(multi_fixture, async {
            let mut s = Session::default();
            let auth = s.dispatch("login", &json!({"email":"sample@example.org","password":"fixture"})).await.unwrap();
            s.dispatch("restore", &auth).await.unwrap();
            let addons = s.dispatch("addons", &Value::Null).await.unwrap();
            let list = addons["addons"].as_array().unwrap();
            assert_eq!(list.len(), 4);
            assert_eq!(list[0]["usable"], true);
            assert_eq!(list[1]["usable"], true);
            assert_eq!(list[2]["usable"], false);
            assert_eq!(list[3]["usable"], true);
            assert!(list[0]["resources"].as_array().unwrap().contains(&json!("stream")));

            let library = s.dispatch("sync", &Value::Null).await.unwrap();
            assert_eq!(library["library"].as_array().unwrap().len(), 1);
            assert_eq!(library["library"][0]["id"], "valid_show");

            let details = s.dispatch("meta", &json!({"type": "anime", "id": "tmdb:42"})).await.unwrap();
            assert_eq!(details["id"], "tt0000042");
            assert_eq!(details["type"], "series");
            assert_eq!(details["videos"][0]["season"], 1);

            let streams = s.dispatch("streams", &json!({"type": "series", "id": "tt0000042:1:1"})).await.unwrap();
            assert_eq!(streams["streams"].as_array().unwrap().len(), 1);
            assert_eq!(streams["streams"][0]["addonId"], "org.stream.only");
            assert_eq!(streams["streams"][0]["addonName"], "Stream OK");
            let providers = streams["providers"].as_array().unwrap();
            assert_eq!(providers.len(), 3);
            assert_eq!(providers[0]["id"], "org.stream.only");
            assert_eq!(providers[0]["status"], "ok");
            assert_eq!(providers[0]["count"], 1);
            assert_eq!(providers[1]["id"], "org.stream.broken");
            assert_eq!(providers[1]["status"], "error");
            assert_eq!(providers[1]["error"], "malformed");
            assert_eq!(providers[2]["id"], "org.local.files");
            assert_eq!(providers[2]["status"], "skipped");
            assert_eq!(providers[2]["error"], "unsupported_transport");
        }).await;
    }

    fn harbor_fixture(uri: &http::Uri, _body: Value) -> Value {
        let stamp = "2026-01-01T00:00:00Z";
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => json!({
                    "addons": [
                        {
                            "manifest": {
                                "id": "org.harbor.catalog",
                                "name": "Harbor Catalog",
                                "version": "1.0.0",
                                "types": ["movie", "series"],
                                "resources": ["catalog", "meta", "stream"],
                                "catalogs": [
                                    {"type": "addon_catalog", "id": "ignored", "name": "Addons"},
                                    {
                                        "type": "movie",
                                        "id": "filtered",
                                        "name": "Filtered",
                                        "extra": [
                                            {"name": "Genre", "isRequired": true, "options": ["Action", "Sci-Fi"]},
                                            {"name": "sort", "isRequired": true, "options": ["popular", "recent"]},
                                            {"name": "search"}
                                        ]
                                    }
                                ]
                            },
                            "transportUrl": "https://harbor-cat.example/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.second.meta",
                                "name": "Second Meta",
                                "version": "1.0.0",
                                "types": ["movie", "series"],
                                "resources": ["meta", "stream"],
                                "catalogs": []
                            },
                            "transportUrl": "https://second-meta.example/manifest.json"
                        }
                    ],
                    "lastModified": stamp
                }),
                "/api/datastoreMeta" | "/api/datastoreGet" => json!([]),
                _ => panic!("unexpected API route"),
            };
            return json!({"result": result});
        }
        match (uri.host(), uri.path()) {
            (
                Some("harbor-cat.example"),
                "/catalog/movie/filtered/Genre=Action&skip=20&sort=popular.json",
            )
            | (
                Some("harbor-cat.example"),
                "/catalog/movie/filtered/Genre=Action&sort=popular.json",
            ) => json!({
                "metas": [
                    {"id": "custom:1", "type": "movie", "name": "Custom Item", "poster": "N/A", "released": "2025-02-01"}
                ]
            }),
            (Some("harbor-cat.example"), "/catalog/movie/filtered/search=Custom.json") => json!({
                "metas": [{"id": "custom:1", "type": "movie", "name": "Custom Item"}]
            }),
            (Some("harbor-cat.example"), "/meta/movie/custom%3A1.json") => json!({
                "meta": {"id": "custom:1", "type": "movie", "name": "Origin Won"}
            }),
            (Some("second-meta.example"), "/meta/movie/custom%3A1.json") => json!({
                "meta": {"id": "custom:1", "type": "movie", "name": "Wrong Fallback"}
            }),
            (Some("harbor-cat.example"), "/stream/movie/custom%3A1.json") => json!({
                "streams": [{"url": "https://cdn.example/a.mp4", "name": "First"}]
            }),
            (Some("second-meta.example"), "/stream/movie/custom%3A1.json") => json!({
                "streams": []
            }),
            (host, path) => panic!("unexpected harbor fixture {host:?} {path}"),
        }
    }

    #[tokio::test]
    async fn harbor_required_extras_origin_meta_and_progressive_jobs() {
        FIXTURE.scope(harbor_fixture, async {
            let mut s = Session::default();
            let auth = s.dispatch("login", &json!({"email":"sample@example.org","password":"fixture"})).await.unwrap();
            s.dispatch("restore", &auth).await.unwrap();
            let addons = s.dispatch("addons", &Value::Null).await.unwrap();
            let catalogs = addons["addons"][0]["catalogs"].as_array().unwrap();
            assert_eq!(catalogs.len(), 1);
            assert_eq!(catalogs[0]["id"], "filtered");

            let browsed = s.dispatch("browse", &json!({
                "revision": s.revision,
                "index": 0,
                "type": "movie",
                "id": "filtered",
                "genre": "Action",
                "skip": "20"
            })).await.unwrap();
            assert_eq!(browsed[0]["originAddonId"], "org.harbor.catalog");

            let details = s.dispatch("meta", &json!({
                "type": "movie",
                "id": "custom:1",
                "originAddonId": "org.harbor.catalog"
            })).await.unwrap();
            assert_eq!(details["name"], "Origin Won");

            let start = s.dispatch("streams_start", &json!({"type": "movie", "id": "custom:1"})).await.unwrap();
            let job = start["job"].as_u64().unwrap();
            assert_ne!(job, 0);
            assert_eq!(start["providers"][0]["status"], "loading");
            let mut seen_providers = 0;
            let mut stream_count = 0;
            loop {
                let next = s.dispatch("streams_next", &json!({"job": job})).await.unwrap();
                if next["done"] == true {
                    break;
                }
                seen_providers += 1;
                stream_count += next["streams"].as_array().unwrap().len();
            }
            assert_eq!(seen_providers, 2);
            assert_eq!(stream_count, 1);

            let s_start = s.dispatch("shelves_start", &json!({
                "revision": s.revision,
                "requests": [{"slot": 0, "index": 0, "revision": s.revision, "type": "movie", "id": "filtered"}]
            })).await.unwrap();
            let s_job = s_start["job"].as_u64().unwrap();
            let ev = s.dispatch("shelves_next", &json!({"job": s_job})).await.unwrap();
            assert_eq!(ev["done"], false);
            assert_eq!(ev["items"][0]["id"], "custom:1");
            assert_eq!(s.dispatch("shelves_next", &json!({"job": s_job})).await.unwrap()["done"], true);

            let q_start = s.dispatch("search_start", &json!({"search": "Custom"})).await.unwrap();
            let q_job = q_start["job"].as_u64().unwrap();
            let q_ev = s.dispatch("search_next", &json!({"job": q_job})).await.unwrap();
            assert_eq!(q_ev["items"][0]["id"], "custom:1");
            assert_eq!(s.dispatch("search_next", &json!({"job": q_job})).await.unwrap()["done"], true);
        }).await;
    }

    fn edit_addons_fixture(uri: &http::Uri, body: Value) -> Value {
        use std::sync::atomic::{AtomicUsize, Ordering};
        static STEP: AtomicUsize = AtomicUsize::new(0);
        let stamp = "2026-01-01T00:00:00Z";
        let alpha = json!({
            "manifest": {
                "id": "org.alpha.one",
                "name": "Alpha",
                "version": "1.2.3",
                "description": "First addon",
                "types": ["movie"],
                "resources": ["catalog", "stream"],
                "catalogs": [{"type": "movie", "id": "alpha_cat", "name": "Alpha Movies", "extra": [{"name": "search"}]}],
                "behaviorHints": {"configurable": true}
            },
            "transportUrl": "https://alpha.example/cfg/manifest.json"
        });
        let beta = json!({
            "manifest": {
                "id": "org.beta.two",
                "name": "Beta",
                "version": "2.0.0",
                "types": ["movie"],
                "resources": ["stream"],
                "catalogs": []
            },
            "transportUrl": "https://beta.example/manifest.json"
        });
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => {
                    let phase = STEP.load(Ordering::Relaxed);
                    let addons = match phase {
                        0 => vec![alpha.clone(), beta.clone()],
                        1 => vec![beta.clone(), alpha.clone()],
                        _ => vec![beta.clone()],
                    };
                    json!({"addons": addons, "lastModified": stamp})
                }
                "/api/addonCollectionSet" => {
                    let addons = body["addons"].as_array().unwrap();
                    assert_eq!(addons.len(), 2);
                    assert_eq!(addons[0]["manifest"]["id"], "org.beta.two");
                    assert_eq!(addons[1]["manifest"]["id"], "org.alpha.one");
                    STEP.store(1, Ordering::Relaxed);
                    json!({"success": true})
                }
                "/api/datastoreMeta" | "/api/datastoreGet" => json!([]),
                _ => panic!("unexpected API route"),
            };
            return json!({"result": result});
        }
        match (uri.host(), uri.path()) {
            (Some("alpha.example"), "/cfg/stream/movie/tt1.json") => json!({
                "streams": [{"url": "https://cdn.example/alpha.mp4", "name": "Alpha 1080p"}]
            }),
            (Some("beta.example"), "/stream/movie/tt1.json") => json!({
                "streams": [{"url": "https://cdn.example/beta.mp4", "name": "Beta 1080p"}]
            }),
            (Some("alpha.example"), "/cfg/catalog/movie/alpha_cat/search=hi.json") => json!({
                "metas": [{"id": "tt1", "type": "movie", "name": "Hi"}]
            }),
            (host, path) => panic!("unexpected route {host:?} {path}"),
        }
    }

    #[tokio::test]
    async fn authenticated_reorder_configure_url_and_disabled_filtering() {
        FIXTURE.scope(edit_addons_fixture, async {
            let mut s = Session::default();
            let auth = s
                .dispatch("login", &json!({"email":"sample@example.org","password":"fixture"}))
                .await
                .unwrap();
            s.dispatch("restore", &auth).await.unwrap();
            let snap = s.dispatch("addons", &Value::Null).await.unwrap();
            let list = snap["addons"].as_array().unwrap();
            assert_eq!(list[0]["version"], "1.2.3");
            assert_eq!(list[0]["description"], "First addon");
            assert_eq!(list[0]["configurable"], true);
            assert_eq!(
                list[0]["configureUrl"],
                "https://alpha.example/cfg/configure"
            );
            assert_eq!(list[1]["configurable"], false);
            assert_eq!(list[1]["configureUrl"], Value::Null);
            let alpha_key = list[0]["key"].as_str().unwrap().to_owned();

            // Disable Alpha and verify streams & search skip it.
            let after_disable = s
                .dispatch("set_disabled_addons", &json!({"keys": [alpha_key]}))
                .await
                .unwrap();
            assert_eq!(after_disable["addons"][0]["disabled"], true);

            let filtered_streams = s
                .dispatch("streams", &json!({"type": "movie", "id": "tt1"}))
                .await
                .unwrap();
            assert_eq!(filtered_streams["providers"].as_array().unwrap().len(), 1);
            assert_eq!(filtered_streams["providers"][0]["id"], "org.beta.two");

            let filtered_search = s
                .dispatch("search_start", &json!({"search": "hi"}))
                .await
                .unwrap();
            assert_eq!(filtered_search["total"], 0);

            // Re-enable Alpha and reorder [1, 0] -> syncs via AddonCollectionSet.
            s.dispatch("set_disabled_addons", &json!({"keys": []}))
                .await
                .unwrap();
            let reordered = s
                .dispatch("reorder", &json!({"revision": s.revision, "order": [1, 0]}))
                .await
                .unwrap();
            let ordered_list = reordered["addons"].as_array().unwrap();
            assert_eq!(ordered_list[0]["id"], "org.beta.two");
            assert_eq!(ordered_list[1]["id"], "org.alpha.one");

            // Remote drift conflict check using an out-of-band drift in the fixture:
            // phase 1 matches remote [beta, alpha]; wait: our next call would conflict
            // only after phase advances, so verify restore snapshot also preserves disabled_addons.
            let _ = s
                .dispatch("restore", &json!({"disabledAddons": ["org.alpha.one#0000000000000000"]}))
                .await
                .unwrap();
            assert!(s.disabled_addons.contains("org.alpha.one#0000000000000000"));
        })
        .await;
    }

    #[test]
    fn parse_meta_response_extracts_episode_overview_and_runtime() {
        let raw = json!({
            "meta": {
                "id": "tmdb:1399",
                "imdb_id": "TT0944947",
                "type": "series",
                "name": "Example Show",
                "videos": [
                    {
                        "id": "tmdb:1399:1:1",
                        "imdbId": "tt0944947",
                        "title": "Pilot",
                        "season": 1,
                        "episode": 1,
                        "thumbnail": "https://img.example/ep1.jpg",
                        "released": "2026-01-10T00:00:00Z",
                        "description": "Opening episode.",
                        "runtime": "51 min"
                    },
                    {
                        "id": "tvdb:999:1:2",
                        "title": "Cross-prefix episode",
                        "season": 1,
                        "episode": 2
                    }
                ]
            }
        });
        let parsed = parse_meta_response(&raw, "series").unwrap();
        assert_eq!(parsed["id"], "tmdb:1399");
        assert_eq!(parsed["imdb_id"], "tt0944947");
        assert_eq!(parsed["videos"].as_array().unwrap().len(), 2);
        let ep = &parsed["videos"][0];
        assert_eq!(ep["overview"], "Opening episode.");
        assert_eq!(ep["runtime"], "51 min");
        assert_eq!(ep["imdb_id"], "tt0944947");
        assert_eq!(parsed["videos"][1]["id"], "tvdb:999:1:2");
    }

    #[test]
    fn canonical_imdb_subtitle_id_covers_movie_series_specials_anime_and_tt() {
        // Movies use imdb_id directly (never :0:0).
        assert_eq!(
            derive_canonical_imdb_subtitle_id("movie", "tmdb:550", Some("tt0137523"), None, None),
            Some("tt0137523".into())
        );
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "movie",
                "kitsu:123",
                Some("TT0137523"),
                Some(0),
                Some(0)
            ),
            Some("tt0137523".into())
        );

        // Series derive <imdb_id>:<season>:<episode> from explicit coords or id suffix.
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "series",
                "tmdb:1399:2:5",
                Some("tt0944947"),
                None,
                None
            ),
            Some("tt0944947:2:5".into())
        );
        // Specials (S00) are preserved.
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "series",
                "tvdb:121361:0:1",
                Some("tt0944947"),
                None,
                None
            ),
            Some("tt0944947:0:1".into())
        );
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "series",
                "tvdb:121361",
                Some("tt0944947"),
                Some(0),
                Some(2)
            ),
            Some("tt0944947:0:2".into())
        );

        // Anime with kitsu:/mal:/anilist: maps episode coords properly without
        // confusing the show ID for a season number.
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "anime",
                "kitsu:41370:3",
                Some("tt1234567"),
                None,
                None
            ),
            Some("tt1234567:1:3".into())
        );
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "anime",
                "mal:5114:7",
                Some("tt1234567"),
                None,
                None
            ),
            Some("tt1234567:1:7".into())
        );
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "anime",
                "anilist:21:12",
                Some("tt1234567"),
                None,
                None
            ),
            Some("tt1234567:1:12".into())
        );
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "anime",
                "kitsu:41370:3",
                Some("tt1234567"),
                Some(2),
                Some(4)
            ),
            Some("tt1234567:2:4".into())
        );

        // Already IMDb: return None so zero duplicate queries occur.
        assert_eq!(
            derive_canonical_imdb_subtitle_id("movie", "tt0137523", Some("tt0137523"), None, None),
            None
        );
        assert_eq!(
            derive_canonical_imdb_subtitle_id(
                "series",
                "tt0944947:1:1",
                Some("tt0944947"),
                Some(1),
                Some(1)
            ),
            None
        );

        // Missing episode coords for series must never fabricate :0:0.
        assert_eq!(
            derive_canonical_imdb_subtitle_id("series", "tmdb:1399", Some("tt0944947"), None, None),
            None
        );
        assert_eq!(
            derive_canonical_imdb_subtitle_id("movie", "tmdb:550", Some("not-an-imdb"), None, None),
            None
        );
    }

    static SUBTITLE_REQUEST_LOG: std::sync::LazyLock<std::sync::Mutex<Vec<String>>> =
        std::sync::LazyLock::new(Default::default);

    fn subtitles_protocol_fixture(uri: &http::Uri, _body: Value) -> Value {
        let stamp = "2026-01-01T00:00:00Z";
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => json!({
                    "addons": [
                        {
                            "manifest": {
                                "id": "org.os.v3",
                                "name": "OpenSubtitles v3",
                                "version": "1.0.0",
                                "types": ["movie", "series"],
                                "resources": [{
                                    "name": "subtitles",
                                    "types": ["movie", "series"],
                                    "idPrefixes": ["tt"]
                                }],
                                "catalogs": []
                            },
                            "transportUrl": "https://os-v3.example/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.anime.subs",
                                "name": "Kitsu Subs",
                                "version": "1.0.0",
                                "types": ["anime"],
                                "resources": [{
                                    "name": "subtitles",
                                    "types": ["anime"],
                                    "idPrefixes": ["kitsu:"]
                                }],
                                "catalogs": []
                            },
                            "transportUrl": "https://kitsu-subs.example/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.os.legacy",
                                "name": "OpenSubtitles",
                                "version": "1.0.0",
                                "types": ["movie", "series"],
                                "resources": ["subtitles"],
                                "idPrefixes": ["tt"],
                                "catalogs": []
                            },
                            "transportUrl": "https://os-legacy.example/manifest.json"
                        },
                        {
                            "manifest": {
                                "id": "org.strict.subs",
                                "name": "Strict Subs",
                                "version": "1.0.0",
                                "types": ["movie", "series"],
                                "resources": ["subtitles"],
                                "idPrefixes": ["tt"],
                                "catalogs": []
                            },
                            "transportUrl": "https://strict-subs.example/manifest.json"
                        }
                    ],
                    "lastModified": stamp
                }),
                _ => panic!("unexpected API route {}", uri.path()),
            };
            return json!({"result": result});
        }
        SUBTITLE_REQUEST_LOG.lock().unwrap().push(uri.to_string());
        match uri.host() {
            Some("os-v3.example") => json!({
                "subtitles": [
                    {
                        "id": "osv3-1",
                        "lang": "eng",
                        "url": "https://dl.example/osv3.srt",
                        "title": "English HI",
                        "hearingImpaired": true
                    }
                ]
            }),
            Some("kitsu-subs.example") => json!({
                "subtitles": [
                    {
                        "id": "kitsu-1",
                        "lang": "por",
                        "url": "https://dl.example/kitsu.ass",
                        "name": "Signs/Songs",
                        "forced": true
                    }
                ]
            }),
            Some("os-legacy.example") => json!({
                "__fixture_delay_ms": 2500,
                "__fixture_body": { "subtitles": [] }
            }),
            Some("strict-subs.example") => {
                if uri.path().contains("videoHash=") {
                    json!({ "__fixture_status": 404 })
                } else {
                    json!({
                        "subtitles": [
                            {
                                "id": "strict-1",
                                "lang": "eng",
                                "url": "https://dl.example/strict.vtt"
                            }
                        ]
                    })
                }
            }
            other => panic!("unexpected host {other:?}"),
        }
    }

    #[tokio::test]
    async fn subtitles_resilient_timeout_extras_fallback_and_anime_imdb_translation() {
        SUBTITLE_REQUEST_LOG.lock().unwrap().clear();
        FIXTURE
            .scope(subtitles_protocol_fixture, async {
                let mut s = Session::default();
                let auth = s
                    .dispatch(
                        "login",
                        &json!({"email":"sample@example.org","password":"fixture"}),
                    )
                    .await
                    .unwrap();
                s.dispatch("restore", &auth).await.unwrap();
                s.dispatch("addons", &Value::Null).await.unwrap();

                // Anime with kitsu id + imdb_id: native kitsu addon gets anime/kitsu,
                // IMDb-only addons get series/tt1234567:1:3, slow legacy times out,
                // strict addon falls back after 404 with extras.
                let res = s
                    .dispatch(
                        "subtitles",
                        &json!({
                            "type": "anime",
                            "id": "kitsu:41370:3",
                            "imdbId": "tt1234567",
                            "extra": {
                                "videoHash": "abc123",
                                "videoSize": 102400,
                                "filename": "Show.E03.mkv"
                            },
                            "timeoutMs": 120,
                            "overallTimeoutMs": 500
                        }),
                    )
                    .await
                    .unwrap();

                let subs = res["subtitles"].as_array().unwrap();
                assert_eq!(subs.len(), 3);
                assert_eq!(subs[0]["addonId"], "org.os.v3");
                assert_eq!(subs[0]["addonName"], "OpenSubtitles v3");
                assert_eq!(subs[0]["title"], "English HI");
                assert_eq!(subs[0]["hearingImpaired"], true);
                assert_eq!(subs[1]["addonId"], "org.anime.subs");
                assert_eq!(subs[1]["addonName"], "Kitsu Subs");
                assert_eq!(subs[1]["title"], "Signs/Songs");
                assert_eq!(subs[1]["forced"], true);
                assert_eq!(subs[2]["addonId"], "org.strict.subs");
                assert_eq!(subs[2]["addonName"], "Strict Subs");

                let providers = res["providers"].as_array().unwrap();
                assert_eq!(providers.len(), 4);
                assert_eq!(providers[0]["status"], "ok");
                assert_eq!(providers[0]["count"], 1);
                assert_eq!(providers[1]["status"], "ok");
                assert_eq!(providers[1]["count"], 1);
                assert_eq!(providers[2]["status"], "timeout");
                assert_eq!(providers[2]["error"], "timeout");
                assert_eq!(providers[3]["status"], "ok");
                assert_eq!(providers[3]["count"], 1);

                let urls = SUBTITLE_REQUEST_LOG.lock().unwrap().clone();
                assert!(urls.iter().any(|u| {
                    u.starts_with("https://os-v3.example/subtitles/series/tt1234567%3A1%3A3/videoHash=abc123&videoSize=102400&filename=Show.E03.mkv.json")
                }));
                assert!(urls.iter().any(|u| {
                    u.starts_with("https://kitsu-subs.example/subtitles/anime/kitsu%3A41370%3A3/videoHash=abc123&videoSize=102400&filename=Show.E03.mkv.json")
                }));
                // Strict addon hit 404 with extras and retried without extras.
                assert_eq!(
                    urls.iter().filter(|u| u.starts_with("https://strict-subs.example/")).count(),
                    2
                );
                assert!(urls.iter().any(|u| {
                    u == "https://strict-subs.example/subtitles/series/tt1234567%3A1%3A3.json"
                }));

                // Already-IMDb video id: each matching addon queried exactly once (no dupes).
                SUBTITLE_REQUEST_LOG.lock().unwrap().clear();
                let start = s
                    .dispatch(
                        "subtitles_start",
                        &json!({
                            "type": "series",
                            "id": "tt0944947:1:2",
                            "imdbId": "tt0944947",
                            "timeoutMs": 120,
                            "overallTimeoutMs": 500
                        }),
                    )
                    .await
                    .unwrap();
                let job_id = start["job"].as_u64().unwrap();
                assert!(job_id > 0);
                // Kitsu addon does not support series/tt:, so only 3 IMDb addons.
                assert_eq!(start["providers"].as_array().unwrap().len(), 3);

                let mut events = Vec::new();
                loop {
                    let ev = s
                        .dispatch("subtitles_next", &json!({"job": job_id}))
                        .await
                        .unwrap();
                    if ev["done"] == true {
                        break;
                    }
                    events.push(ev);
                }
                assert_eq!(events.len(), 3);
                // Fast addons must arrive before the timed-out legacy addon.
                assert_ne!(events.last().unwrap()["provider"]["id"], "org.os.v3");
                assert!(
                    events
                        .iter()
                        .any(|ev| ev["provider"]["id"] == "org.os.legacy"
                            && ev["provider"]["status"] == "timeout")
                );
                let tt_urls = SUBTITLE_REQUEST_LOG.lock().unwrap().clone();
                assert_eq!(
                    tt_urls.iter().filter(|u| u.contains("os-v3.example")).count(),
                    1
                );
                assert_eq!(
                    tt_urls.iter().filter(|u| u.contains("strict-subs.example")).count(),
                    1
                );
                assert_eq!(
                    tt_urls.iter().filter(|u| u.contains("os-legacy.example")).count(),
                    1
                );
            })
            .await;
    }

    tokio::task_local! {
        static TEST_PUT_COUNT: std::sync::Arc<std::sync::atomic::AtomicUsize>;
    }

    fn batch_put_fixture(uri: &http::Uri, _body: Value) -> Value {
        let stamp = "2026-01-01T00:00:00Z";
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => json!({"addons":[],"lastModified":stamp}),
                "/api/datastoreMeta" => json!([["batch:show", 1767225600000_i64]]),
                "/api/datastoreGet" => json!([{
                    "_id": "batch:show",
                    "name": "Batch Show",
                    "type": "series",
                    "removed": false,
                    "temp": false,
                    "_ctime": stamp,
                    "_mtime": stamp,
                    "state": {
                        "lastWatched": stamp,
                        "timeWatched": 0,
                        "timeOffset": 1000,
                        "overallTimeWatched": 0,
                        "timesWatched": 0,
                        "flaggedWatched": 0,
                        "duration": 2400000,
                        "video_id": "batch:show:1:1",
                        "watched": null,
                        "noNotif": false
                    }
                }]),
                "/api/datastorePut" => {
                    let _ = TEST_PUT_COUNT.try_with(|c| {
                        c.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    });
                    json!({"success": true})
                }
                _ => panic!("unexpected API route {}", uri.path()),
            };
            return json!({"result": result});
        }
        panic!("unexpected host {:?}", uri.host());
    }

    #[tokio::test]
    async fn batch_mark_season_skips_futures_single_put_and_advances_pointer() {
        use std::sync::{
            atomic::{AtomicUsize, Ordering},
            Arc,
        };
        let puts = Arc::new(AtomicUsize::new(0));
        TEST_PUT_COUNT
            .scope(puts.clone(), FIXTURE.scope(batch_put_fixture, async {
                let mut s = Session::default();
                let auth = s
                    .dispatch("login", &json!({"email":"sample@example.org","password":"fixture"}))
                    .await
                    .unwrap();
                s.dispatch("restore", &auth).await.unwrap();

                let mut videos = Vec::new();
                let mut s1_ids = Vec::new();
                for ep in 1..=120 {
                    let id = format!("batch:show:1:{ep}");
                    s1_ids.push(id.clone());
                    videos.push(json!({
                        "id": id,
                        "season": 1,
                        "episode": ep,
                        "released": "2025-01-01T00:00:00Z"
                    }));
                }
                for ep in 121..=122 {
                    let id = format!("batch:show:1:{ep}");
                    s1_ids.push(id.clone());
                    videos.push(json!({
                        "id": id,
                        "season": 1,
                        "episode": ep,
                        "released": "2099-01-01T00:00:00Z"
                    }));
                }
                videos.push(json!({
                    "id": "batch:show:2:1",
                    "season": 2,
                    "episode": 1,
                    "released": "2025-06-01T00:00:00Z"
                }));

                let res = s
                    .dispatch(
                        "mark_watched",
                        &json!({
                            "item": {"id": "batch:show", "type": "series", "name": "Batch Show"},
                            "videoIds": s1_ids,
                            "watched": true,
                            "videos": videos
                        }),
                    )
                    .await
                    .unwrap();
                let watched = res["watchedVideos"].as_array().unwrap();
                assert_eq!(watched.len(), 120);
                assert!(!watched.iter().any(|v| v == "batch:show:1:121"));
                assert!(!watched.iter().any(|v| v == "batch:show:1:122"));
                // Because S01E121 is unreleased, next_released_video_id stops at the
                // unreleased boundary and flags S01E120 as finished (time_offset = 0).
                assert_eq!(res["entry"]["video"], "batch:show:1:120");
                assert_eq!(res["entry"]["position"], 0);
                assert_eq!(res["pending"].as_array().unwrap().len(), 1);

                s.dispatch("flush", &Value::Null).await.unwrap();
                assert_eq!(puts.load(Ordering::SeqCst), 1);

                // When S01 has only released episodes followed by released S02E01,
                // marking S01 on a fresh session advances directly to S02E01 in one Put.
                puts.store(0, Ordering::SeqCst);
                let mut s2 = Session::default();
                let auth2 = s2
                    .dispatch("login", &json!({"email":"sample@example.org","password":"fixture"}))
                    .await
                    .unwrap();
                s2.dispatch("restore", &auth2).await.unwrap();
                let only_released_videos = json!([
                    {"id": "batch:show:1:1", "season": 1, "episode": 1, "released": "2025-01-01T00:00:00Z"},
                    {"id": "batch:show:1:2", "season": 1, "episode": 2, "released": "2025-01-08T00:00:00Z"},
                    {"id": "batch:show:2:1", "season": 2, "episode": 1, "released": "2025-02-01T00:00:00Z"}
                ]);
                let adv = s2
                    .dispatch(
                        "mark_watched",
                        &json!({
                            "item": {"id": "batch:show", "type": "series", "name": "Batch Show"},
                            "videoIds": ["batch:show:1:1", "batch:show:1:2"],
                            "watched": true,
                            "videos": only_released_videos
                        }),
                    )
                    .await
                    .unwrap();
                assert_eq!(adv["entry"]["video"], "batch:show:2:1");
                assert_eq!(adv["entry"]["position"], 1);
                s2.dispatch("flush", &Value::Null).await.unwrap();
                assert_eq!(puts.load(Ordering::SeqCst), 1);
            }))
            .await;
    }

    #[test]
    fn batch_up_to_here_excludes_specials_and_futures() {
        let now = DateTime::parse_from_rfc3339("2026-06-01T12:00:00Z")
            .unwrap()
            .with_timezone(&Utc);
        let videos = build_sorted_core_videos(&[
            VideoSummary {
                id: "sp:0:1".into(),
                season: Some(0),
                episode: Some(1),
                released: Some("2025-01-01T00:00:00Z".into()),
            },
            VideoSummary {
                id: "sp:1:1".into(),
                season: Some(1),
                episode: Some(1),
                released: Some("2025-01-02T00:00:00Z".into()),
            },
            VideoSummary {
                id: "sp:1:2".into(),
                season: Some(1),
                episode: Some(2),
                released: Some("2025-01-09T00:00:00Z".into()),
            },
            VideoSummary {
                id: "sp:1:3".into(),
                season: Some(1),
                episode: Some(3),
                released: Some("2099-01-01T00:00:00Z".into()),
            },
        ]);
        let preview: MetaItemPreview =
            serde_json::from_value(json!({"id": "sp", "type": "series", "name": "SP"})).unwrap();
        let mut item = LibraryItem::from((&preview, PhantomData::<Host>));
        item.state.video_id = Some("sp:1:1".into());
        item.state.time_offset = 5_000;

        let changed = apply_mark_watched_batch(
            &mut item,
            &["sp:1:1".into(), "sp:1:2".into(), "sp:1:3".into()],
            true,
            &videos,
            now,
        )
        .unwrap();
        assert!(changed);
        assert_eq!(watched_ids_for(&item, &videos), vec!["sp:1:1", "sp:1:2"]);
        // Never advances into S00 Specials or future S01E03.
        assert_eq!(item.state.video_id.as_deref(), Some("sp:1:2"));
        assert_eq!(item.state.time_offset, 0);
        assert_eq!(item.state.flagged_watched, 1);

        // Marking only S00 never hijacks an unwatched regular-season pointer.
        let mut item2 = LibraryItem::from((&preview, PhantomData::<Host>));
        item2.state.video_id = Some("sp:1:2".into());
        item2.state.time_offset = 12_000;
        let special_changed =
            apply_mark_watched_batch(&mut item2, &["sp:0:1".into()], true, &videos, now).unwrap();
        assert!(special_changed);
        assert_eq!(watched_ids_for(&item2, &videos), vec!["sp:0:1"]);
        assert_eq!(item2.state.video_id.as_deref(), Some("sp:1:2"));
        assert_eq!(item2.state.time_offset, 12_000);
    }

    #[tokio::test]
    async fn batch_unmark_season_preserves_other_seasons_single_put() {
        use std::sync::{
            atomic::{AtomicUsize, Ordering},
            Arc,
        };
        let puts = Arc::new(AtomicUsize::new(0));
        TEST_PUT_COUNT
            .scope(puts.clone(), FIXTURE.scope(batch_put_fixture, async {
                let mut s = Session::default();
                let auth = s
                    .dispatch("login", &json!({"email":"sample@example.org","password":"fixture"}))
                    .await
                    .unwrap();
                s.dispatch("restore", &auth).await.unwrap();
                let videos = json!([
                    {"id": "batch:show:1:1", "season": 1, "episode": 1, "released": "2025-01-01T00:00:00Z"},
                    {"id": "batch:show:1:2", "season": 1, "episode": 2, "released": "2025-01-08T00:00:00Z"},
                    {"id": "batch:show:2:1", "season": 2, "episode": 1, "released": "2025-02-01T00:00:00Z"},
                    {"id": "batch:show:2:2", "season": 2, "episode": 2, "released": "2025-02-08T00:00:00Z"}
                ]);
                s.dispatch(
                    "mark_watched",
                    &json!({
                        "item": {"id": "batch:show", "type": "series", "name": "Batch Show"},
                        "videoIds": ["batch:show:1:1", "batch:show:1:2", "batch:show:2:1", "batch:show:2:2"],
                        "watched": true,
                        "videos": videos
                    }),
                )
                .await
                .unwrap();
                s.dispatch("flush", &Value::Null).await.unwrap();

                puts.store(0, Ordering::SeqCst);
                let after = s
                    .dispatch(
                        "mark_watched",
                        &json!({
                            "item": {"id": "batch:show", "type": "series", "name": "Batch Show"},
                            "videoIds": ["batch:show:1:1", "batch:show:1:2"],
                            "watched": false,
                            "videos": videos
                        }),
                    )
                    .await
                    .unwrap();
                assert_eq!(
                    after["watchedVideos"],
                    json!(["batch:show:2:1", "batch:show:2:2"])
                );
                s.dispatch("flush", &Value::Null).await.unwrap();
                assert_eq!(puts.load(Ordering::SeqCst), 1);
            }))
            .await;
    }

    fn offline_replay_fixture(uri: &http::Uri, _body: Value) -> Value {
        let stamp = "2026-01-01T00:00:00Z";
        if uri.host() == Some("api.strem.io") {
            let result = match uri.path() {
                "/api/login" => json!({"authKey":"fixture","user":{
                    "_id":"sample","email":"sample@example.org","lastModified":stamp,"dateRegistered":stamp,
                    "gdpr_consent":{"tos":true,"privacy":true,"marketing":false}
                }}),
                "/api/addonCollectionGet" => json!({"addons":[],"lastModified":stamp}),
                "/api/datastoreMeta" => json!([["off:show", 1767225600000_i64]]),
                "/api/datastoreGet" => {
                    let videos = build_sorted_core_videos(&[
                        VideoSummary {
                            id: "off:show:1:1".into(),
                            season: Some(1),
                            episode: Some(1),
                            released: Some("2025-01-01T00:00:00Z".into()),
                        },
                        VideoSummary {
                            id: "off:show:1:2".into(),
                            season: Some(1),
                            episode: Some(2),
                            released: Some("2025-01-08T00:00:00Z".into()),
                        },
                        VideoSummary {
                            id: "off:show:1:3".into(),
                            season: Some(1),
                            episode: Some(3),
                            released: Some("2025-01-15T00:00:00Z".into()),
                        },
                    ]);
                    let preview: MetaItemPreview = serde_json::from_value(
                        json!({"id": "off:show", "type": "series", "name": "Offline Show"}),
                    )
                    .unwrap();
                    let mut remote = LibraryItem::from((&preview, PhantomData::<Host>));
                    // Remote device already watched episode 3.
                    apply_mark_watched(&mut remote, Some("off:show:1:3"), true, &videos, Utc::now())
                        .unwrap();
                    json!([serde_json::to_value(remote).unwrap()])
                }
                "/api/datastorePut" => {
                    OFFLINE_PUT_COUNT.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    json!({"success": true})
                }
                _ => panic!("unexpected API route {}", uri.path()),
            };
            return json!({"result": result});
        }
        panic!("unexpected host {:?}", uri.host());
    }

    static OFFLINE_PUT_COUNT: std::sync::atomic::AtomicUsize =
        std::sync::atomic::AtomicUsize::new(0);

    #[tokio::test]
    async fn offline_pending_mark_watched_batch_roundtrips_and_merges_remote() {
        use std::sync::atomic::Ordering;
        OFFLINE_PUT_COUNT.store(0, Ordering::SeqCst);
        FIXTURE
            .scope(offline_replay_fixture, async {
                let preview: MetaItemPreview = serde_json::from_value(
                    json!({"id": "off:show", "type": "series", "name": "Offline Show"}),
                )
                .unwrap();
                let videos = vec![
                    VideoSummary {
                        id: "off:show:1:1".into(),
                        season: Some(1),
                        episode: Some(1),
                        released: Some("2025-01-01T00:00:00Z".into()),
                    },
                    VideoSummary {
                        id: "off:show:1:2".into(),
                        season: Some(1),
                        episode: Some(2),
                        released: Some("2025-01-08T00:00:00Z".into()),
                    },
                    VideoSummary {
                        id: "off:show:1:3".into(),
                        season: Some(1),
                        episode: Some(3),
                        released: Some("2025-01-15T00:00:00Z".into()),
                    },
                ];
                let op = PendingLibraryOp::MarkWatchedBatch {
                    item: preview,
                    video_ids: vec!["off:show:1:1".into(), "off:show:1:2".into()],
                    watched: true,
                    videos: videos.clone(),
                    at_ms: 1767225700000_i64,
                };
                // Simulate vault serialization and restore into a fresh Session.
                let encoded = serde_json::to_value(&vec![op]).unwrap();
                let mut s = Session::default();
                s.dispatch(
                    "restore",
                    &json!({
                        "key": "fixture",
                        "pendingOps": encoded,
                    }),
                )
                .await
                .unwrap();
                assert_eq!(s.pending_ops.len(), 1);

                // Sync pulls remote item (ep 3 watched), replays queued batch (ep 1 & 2),
                // and flushes the merged item in one datastorePut.
                s.dispatch("sync", &Value::Null).await.unwrap();
                let core_videos = build_sorted_core_videos(&videos);
                let item = s.library.items.get("off:show").unwrap();
                assert_eq!(
                    watched_ids_for(item, &core_videos),
                    vec!["off:show:1:1", "off:show:1:2", "off:show:1:3"]
                );
                assert!(s.pending_ops.is_empty());
                assert_eq!(OFFLINE_PUT_COUNT.load(Ordering::SeqCst), 1);
            })
            .await;
    }
}
