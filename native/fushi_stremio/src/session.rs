use crate::{
    Result,
    env::{Host, valid_url},
};
use chrono::Utc;
use futures::{StreamExt, stream};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Value, json};
use std::{collections::HashMap, marker::PhantomData};
use stremio_core::{
    constants::LIBRARY_COLLECTION_NAME,
    runtime::{Env, EnvError},
    types::{
        addon::{Descriptor, ExtraValue, ResourcePath, ResourceResponse},
        api::{
            APIRequest, AddonAction, AuthRequest, AuthResponse, CollectionResponse,
            DatastoreCommand, DatastoreRequest, FetchRequestParams, LibraryItemModified,
            SuccessResponse, fetch_api,
        },
        library::{LibraryBucket, LibraryItem},
        profile::{AuthKey, Profile},
        resource::MetaItemPreview,
    },
};
use url::Url;

#[derive(Default)]
pub struct Session {
    key: Option<AuthKey>,
    addons: Vec<Descriptor>,
    library: LibraryBucket,
    library_loaded: bool,
    dirty: HashMap<String, LibraryItem>,
    revision: u64,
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
    pub async fn dispatch(&mut self, op: &str, req: &Value) -> Result<Value> {
        match op {
            "restore" => {
                let key = req["key"]
                    .as_str()
                    .filter(|s| !s.is_empty())
                    .map(|s| AuthKey(s.to_owned()));
                let pending = if key.is_some() && !req["pending"].is_null() {
                    serde_json::from_value::<Vec<LibraryItem>>(req["pending"].clone())
                        .map_err(|_| "storage")?
                } else {
                    vec![]
                };
                *self = Self {
                    key,
                    revision: self.revision + 1,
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
                    revision: self.revision + 1,
                    ..Default::default()
                };
                Ok(json!({"key":self.key}))
            }
            "logout" => {
                let key = self.key.take();
                *self = Self {
                    addons: Profile::default().addons,
                    revision: self.revision + 1,
                    ..Default::default()
                };
                if let Some(auth_key) = key {
                    let _: SuccessResponse = api(&APIRequest::Logout { auth_key }).await?;
                }
                Ok(self.snapshot())
            }
            "addons" => {
                if let Some(key) = &self.key {
                    self.addons = collection(key).await?;
                    self.revision += 1;
                }
                Ok(self.snapshot())
            }
            "install" | "uninstall" => self.edit_addons(req, op == "install").await,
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
                        let rows: Vec<LibraryItem> = datastore(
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
                        let remote: Vec<LibraryItem> = datastore(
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
            _ => Err("command"),
        }
    }

    fn snapshot(&self) -> Value {
        let mut addons = vec![];
        for (index, d) in self.addons.iter().enumerate() {
            let mut catalogs = vec![];
            for c in &d.manifest.catalogs {
                let extras: Vec<_> = c
                    .extra
                    .iter()
                    .map(|p| json!({"name":p.name,"required":p.is_required,"options":p.options}))
                    .collect();
                catalogs.push(json!({"type":c.r#type,"name":c.name,"id":c.id,"extras":extras}));
            }
            addons.push(json!({
                "index":index,"revision":self.revision,"id":d.manifest.id,
                "name":d.manifest.name,"protected":d.flags.protected,"catalogs":catalogs
            }));
        }
        json!({"addons":addons})
    }

    async fn edit_addons(&mut self, req: &Value, install: bool) -> Result<Value> {
        let mut next = self.addons.clone();
        if install {
            let url = Url::parse(field(req, "url")?).map_err(|_| "manifest")?;
            if !valid_url(&url) || !url.path().ends_with("/manifest.json") {
                return Err("manifest");
            }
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
            if next.iter().any(|d| d.transport_url == url) {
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

    async fn resources(&self, op: &str, r: &Value) -> Result<Value> {
        let mut jobs = vec![];
        let path = |resource: &str, ty: &str, id: &str| {
            let mut path = ResourcePath::without_extra(resource, ty, id);
            for k in ["search", "genre", "skip"] {
                if let Some(s) = r[k].as_str().filter(|s| !s.is_empty()) {
                    path.extra.push(ExtraValue {
                        name: k.into(),
                        value: s.into(),
                    })
                }
            }
            if let Some(filters) = r["filters"].as_object() {
                for (name, value) in filters {
                    if let Some(value) = value.as_str() {
                        path.extra.push(ExtraValue {
                            name: name.clone(),
                            value: value.into(),
                        });
                    }
                }
            }
            path
        };
        if op == "search" {
            field(r, "search")?;
            for d in &self.addons {
                for c in &d.manifest.catalogs {
                    let p = path("catalog", &c.r#type, &c.id);
                    if c.is_extra_supported(&p.extra) {
                        jobs.push((d, p));
                    }
                }
            }
        } else {
            let p = path(
                if op == "browse" {
                    "catalog"
                } else if op == "streams" {
                    "stream"
                } else {
                    op
                },
                field(r, "type")?,
                field(r, "id")?,
            );
            if op == "browse" {
                let d = &self.addons[self.index(r)?];
                if !d.manifest.is_resource_supported(&p) {
                    return Err("filter");
                }
                jobs.push((d, p));
            } else {
                for d in &self.addons {
                    if d.manifest.is_resource_supported(&p) {
                        jobs.push((d, p.clone()))
                    }
                }
            }
        }
        if jobs.is_empty() {
            return if op == "meta" {
                Err("unavailable")
            } else {
                Ok(json!([]))
            };
        }
        let mut requests = stream::iter(jobs.into_iter().map(|(addon, path)| async move {
            if !valid_url(&addon.transport_url) {
                return Err("unsupported");
            }
            Host::addon_transport(&addon.transport_url)
                .resource(&path)
                .await
                .map_err(network)
        }))
        .buffered(3);
        let mut out = Vec::new();
        let mut valid = false;
        // Preserve successful responses even when a slow provider exhausts
        // the per-command deadline. Dropping the stream cancels outstanding work.
        let deadline = tokio::time::Instant::now() + std::time::Duration::from_secs(18);
        while let Ok(Some(answer)) = tokio::time::timeout_at(deadline, requests.next()).await {
            match (op, answer) {
                ("meta", Ok(ResourceResponse::Meta { meta }))
                    if meta.preview.id == r["id"] && meta.preview.r#type == r["type"] =>
                {
                    return Ok(json!(meta));
                }
                ("browse" | "search", Ok(ResourceResponse::Metas { metas })) => {
                    out.extend(metas.iter().map(|v| json!(v)))
                }
                ("browse" | "search", Ok(ResourceResponse::MetasDetailed { metas_detailed })) => {
                    out.extend(metas_detailed.iter().map(|v| json!(v.preview)))
                }
                ("streams", Ok(ResourceResponse::Streams { streams })) => {
                    out.extend(streams.iter().map(|v| json!(v)))
                }
                ("subtitles", Ok(ResourceResponse::Subtitles { subtitles })) => {
                    out.extend(subtitles.iter().map(|v| json!(v)))
                }
                _ => continue,
            }
            valid = true;
            if out.len() > 2000 {
                return Err("size");
            }
        }
        if valid {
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
            s.dispatch("sync",&Value::Null).await.unwrap();
            let page=s.dispatch("browse",&json!({"revision":s.revision,"index":0,"type":"anime","id":"shows","genre":"Drama","skip":"5"})).await.unwrap();
            assert_eq!(page,s.dispatch("search",&json!({"search":"Show"})).await.unwrap());
            let details=s.dispatch("meta",&page[0]).await.unwrap();
            assert_eq!(details["videos"][0]["id"],"episode");
            let video=json!({"type":"anime","id":"episode"});
            let streams=s.dispatch("streams",&video).await.unwrap();
            assert_eq!(streams[0]["behaviorHints"]["proxyHeaders"]["request"]["Referer"],"https://media.example/");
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
}
