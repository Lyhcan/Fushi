use crate::{
    Result,
    env::{
        Host, build_addon_resource_url, fetch_addon_json, normalize_transport_url,
        parse_manifest_url, sanitize_accept_language, spawn_with_env,
    },
};
use chrono::Utc;
use futures::{StreamExt, stream};
use serde::{Serialize, de::DeserializeOwned};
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
        resource::MetaItemPreview,
    },
};
use tokio::sync::mpsc;
use url::Url;

enum StreamJobEvent {
    Stream {
        provider: Value,
        streams: Vec<Value>,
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

#[derive(Default)]
pub struct Session {
    key: Option<AuthKey>,
    addons: Vec<Descriptor>,
    disabled_addons: HashSet<String>,
    library: LibraryBucket,
    library_loaded: bool,
    dirty: HashMap<String, LibraryItem>,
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
                *self = Self {
                    key,
                    disabled_addons,
                    revision: self.revision + 1,
                    accept_language,
                    next_job: self.next_job,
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
                    let ids: Vec<_> = meta
                        .into_iter()
                        .filter_map(|LibraryItemModified(id, mtime)| {
                            let known = self.library.items.get(&id);
                            (known.is_none_or(|i| {
                                i.mtime.timestamp_millis() < mtime.timestamp_millis()
                            }) || self.dirty.contains_key(&id))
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
                    self.flush(&key).await?;
                }
                Ok(self.library_view())
            }
            "change" => self.change(req),
            "flush" => {
                if let Some(key) = self.key.clone() {
                    if !self.dirty.is_empty() {
                        let ids: Vec<_> = self.dirty.keys().cloned().collect();
                        let LibraryItemsResponse(remote) = datastore(
                            &key,
                            DatastoreCommand::Get {
                                ids: ids.clone(),
                                all: false,
                            },
                        )
                        .await?;
                        self.reconcile(remote);
                        self.flush(&key).await?;
                        let changes: Vec<_> = ids
                            .iter()
                            .filter_map(|id| self.library.items.get(id))
                            .map(entry)
                            .collect();
                        return Ok(json!({"changes":changes,"pending":[]}));
                    }
                }
                Ok(self.library_view())
            }
            "browse" | "streams" | "subtitles" | "meta" | "search" => self.resources(op, req).await,
            "streams_start" => self.start_streams(req),
            "search_start" => self.start_search(req),
            "shelves_start" => self.start_shelves(req),
            "streams_next" | "search_next" | "shelves_next" => self.next_job_event(op, req).await,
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
            for url in origin_urls {
                if let Ok(Ok(meta)) = tokio::time::timeout(
                    std::time::Duration::from_secs(12),
                    fetch_addon_json(&url, lang),
                )
                .await
                {
                    if let Ok(parsed) = parse_meta_response(&meta, ty) {
                        return Ok(parsed);
                    }
                }
            }
            if other_urls.is_empty() {
                return Err("unavailable");
            }
            let mut requests = stream::iter(other_urls.into_iter().map(|url| async move {
                match fetch_addon_json(&url, lang).await {
                    Ok(val) => parse_meta_response(&val, ty),
                    Err(code) => Err(code),
                }
            }))
            .buffer_unordered(4);
            let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(20);
            while let Ok(Some(answer)) = tokio::time::timeout_at(deadline, requests.next()).await {
                if let Ok(parsed) = answer {
                    return Ok(parsed);
                }
            }
            return Err("unavailable");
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
        } else if op == "subtitles" {
            let ty = field(r, "type")?;
            let id = field(r, "id")?;
            let p = ResourcePath::without_extra("subtitles", ty, id);
            for d in &self.addons {
                if !self.is_addon_disabled(d) && supports_resource(&d.manifest, &p) {
                    if let Some(base) = normalize_transport_url(&d.transport_url) {
                        if let Some(url) = build_addon_resource_url(&base, "subtitles", ty, id, &[]) {
                            jobs.push((d.manifest.id.clone(), ty.to_owned(), url));
                        }
                    }
                }
            }
        } else {
            return Err("command");
        }
        if jobs.is_empty() {
            return Ok(json!([]));
        }
        let job_count = jobs.len();
        let mut requests = stream::iter(jobs.into_iter().enumerate().map(|(job_idx, (addon_id, ty, url))| {
            async move {
                let answer = fetch_addon_json(&url, lang).await.and_then(|val| {
                    if op == "subtitles" {
                        parse_subtitles_response(&val)
                    } else {
                        parse_catalog_response(&val, &ty, Some(&addon_id))
                    }
                });
                (job_idx, answer)
            }
        }))
        .buffer_unordered(6);
        let mut buckets: Vec<Vec<Value>> = vec![Vec::new(); job_count];
        let mut valid = false;
        let deadline = tokio::time::Instant::now()
            + std::time::Duration::from_secs(if op == "subtitles" { 10 } else { 20 });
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

    fn change(&mut self, req: &Value) -> Result<Value> {
        let preview: MetaItemPreview =
            serde_json::from_value(req["item"].clone()).map_err(|_| "invalid")?;
        // The API replaces a complete LibraryItem. Until the first pull succeeds
        // we can safely edit only records recovered from the secure queue.
        if self.key.is_some() && !self.library_loaded && !self.dirty.contains_key(&preview.id) {
            return Err("sync_required");
        }
        let mut item = self
            .library
            .items
            .get(&preview.id)
            .cloned()
            .unwrap_or_else(|| LibraryItem::from((&preview, PhantomData::<Host>)));
        let now = Utc::now();
        if let Some(fav) = req["favorite"].as_bool() {
            item.removed = !fav;
            item.temp = false;
        } else {
            let id = field(req, "video")?;
            let offset = req["position"].as_u64().ok_or("invalid")?;
            let duration = req["duration"]
                .as_u64()
                .filter(|v| *v > 0)
                .ok_or("invalid")?;
            let state = &mut item.state;
            if state.video_id.as_deref() != Some(id) {
                state.time_watched = 0;
            }
            state.video_id = Some(id.into());
            state.duration = duration;
            state.last_watched = Some(now);
            state.time_offset = offset.min(duration);
            item.temp = item.removed;
            if offset >= duration {
                item.mark_as_watched::<Host>(true);
            }
        }
        item.mtime = now;
        if self.key.is_some() && item.should_sync::<Host>() {
            self.dirty.insert(item.id.clone(), item.clone());
        }
        self.library.items.insert(item.id.clone(), item.clone());
        Ok(json!({"entry":entry(&item),"pending":self.pending()}))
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
        json!({"library":items,"pending":self.pending()})
    }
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
            if let Some(overview) = vo
                .get("overview")
                .and_then(as_stringish)
                .or_else(|| vo.get("description").and_then(as_stringish))
            {
                item.insert("overview".into(), Value::String(overview));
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

fn parse_subtitles_response(val: &Value) -> Result<Vec<Value>> {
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
        out.push(json!({"id": id, "lang": lang, "url": url}));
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
    json!({"id":i.id,"name":i.name,"type":i.r#type,"poster":i.poster,"video":i.state.video_id,
        "position":i.state.time_offset,"duration":i.state.duration,"updated":i.mtime.timestamp_millis(),
        "favorite":!i.removed,"continue":i.is_in_continue_watching(),"watched":i.watched()})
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

    #[test]
    fn pending_and_remote_changes_obey_core_timestamps() {
        let mut s = Session {
            key: Some(AuthKey(String::new())),
            ..Default::default()
        };
        let req = json!({"item":{"id":"ep","type":"series","name":"Example"},"video":"ep:2:3","duration":90000,"position":2000});
        assert_eq!(s.change(&req), Err("sync_required"));
        s.library_loaded = true;
        let result = s.change(&req).unwrap();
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
            assert_eq!(s.dispatch("subtitles",&video).await.unwrap()[0]["lang"],"eng");
            let changed=s.change(&json!({"item":page[0],"video":"episode","position":12000,"duration":30000})).unwrap();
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
}
