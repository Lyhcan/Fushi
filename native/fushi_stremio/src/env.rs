//! Core network environment. Only resource and account futures run here.
//! The full model runtime, file buckets and analytics are intentionally absent.
use chrono::{DateTime, Utc};
use http::{
    HeaderMap, HeaderValue, Method, Request,
    header::{ACCEPT, ACCEPT_LANGUAGE},
};
use serde::{Deserialize, Serialize};
use std::{future::Future, time::Duration};
use stremio_core::{
    models::{ctx::Ctx, streaming_server::StreamingServer},
    runtime::{Env, EnvError, EnvFuture, TryEnvFuture},
    types::remote_config::ClientInfo,
};
use url::Url;

const BROWSER_UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36";

pub struct Host;
#[cfg(test)]
tokio::task_local! {
    pub static FIXTURE: fn(&http::Uri, serde_json::Value) -> serde_json::Value;
}

tokio::task_local! {pub static HTTP: reqwest::Client;}

pub fn client() -> crate::Result<reqwest::Client> {
    let redirect = reqwest::redirect::Policy::custom(|attempt| {
        if attempt.previous().len() > 5 || !valid_url(attempt.url()) {
            attempt.stop()
        } else {
            attempt.follow()
        }
    });
    let mut headers = HeaderMap::new();
    headers.insert(ACCEPT, HeaderValue::from_static("application/json"));
    headers.insert(ACCEPT_LANGUAGE, HeaderValue::from_static("en-US,en;q=0.9"));
    reqwest::Client::builder()
        .https_only(true)
        .redirect(redirect)
        .default_headers(headers)
        .timeout(Duration::from_secs(25))
        .pool_max_idle_per_host(2)
        .pool_idle_timeout(Duration::from_secs(30))
        .user_agent(BROWSER_UA)
        .build()
        .map_err(|_| "client")
}

pub fn spawn_with_env<F>(future: F) -> tokio::task::JoinHandle<()>
where
    F: Future<Output = ()> + Send + 'static,
{
    let client = HTTP.try_with(Clone::clone).ok();
    #[cfg(test)]
    if let Ok(fixture) = FIXTURE.try_with(|f| *f) {
        return match client {
            Some(c) => tokio::spawn(HTTP.scope(c, FIXTURE.scope(fixture, future))),
            None => tokio::spawn(FIXTURE.scope(fixture, future)),
        };
    }
    match client {
        Some(c) => tokio::spawn(HTTP.scope(c, future)),
        None => tokio::spawn(future),
    }
}

pub fn valid_url(url: &Url) -> bool {
    url.scheme() == "https"
        && url.username().is_empty()
        && url.password().is_none()
        && url.fragment().is_none()
        && matches!(url.host(),Some(url::Host::Domain(d)) if d.contains('.') && !d.ends_with(".localhost") && !d.ends_with(".local"))
}

pub fn normalize_transport_url(url: &Url) -> Option<Url> {
    let normalized = if url.scheme() == "stremio" {
        let rest = url.as_str().strip_prefix("stremio://")?;
        Url::parse(&format!("https://{rest}")).ok()?
    } else {
        url.clone()
    };
    valid_url(&normalized).then_some(normalized)
}

pub fn parse_manifest_url(raw: &str) -> Option<Url> {
    let mut current = raw.trim().to_owned();
    if current
        .get(..10)
        .is_some_and(|prefix| prefix.eq_ignore_ascii_case("stremio://"))
    {
        current = format!("https://{}", &current[10..]);
    }
    let lowered = current.to_ascii_lowercase();
    for suffix in ["/#/configure/", "/#/configure", "/configure/", "/configure"] {
        if lowered.ends_with(suffix) {
            let cut = current.len() - suffix.len();
            current.truncate(cut);
            current.push_str("/manifest.json");
            break;
        }
    }
    let url = Url::parse(&current).ok()?;
    (valid_url(&url) && url.path().ends_with("/manifest.json")).then_some(url)
}

pub fn sanitize_accept_language(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 64 {
        return None;
    }
    trimmed
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b',' | b'.' | b';' | b'=' | b' '))
        .then(|| trimmed.to_owned())
}

pub fn encode_uri_component(input: &str) -> String {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut out = String::with_capacity(input.len());
    for byte in input.as_bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.' | b'~') {
            out.push(*byte as char);
        } else {
            out.push('%');
            out.push(HEX[(byte >> 4) as usize] as char);
            out.push(HEX[(byte & 0x0F) as usize] as char);
        }
    }
    out
}

pub fn build_addon_resource_url(
    transport_url: &Url,
    resource: &str,
    ty: &str,
    id: &str,
    extra: &[(String, String)],
) -> Option<Url> {
    let path = transport_url.path();
    let suffix = "/manifest.json";
    if path.len() < suffix.len()
        || !path[path.len() - suffix.len()..].eq_ignore_ascii_case(suffix)
    {
        return None;
    }
    let base_path = &path[..path.len() - suffix.len()];
    let tail = if extra.is_empty() {
        format!(
            "/{}/{}/{}.json",
            encode_uri_component(resource),
            encode_uri_component(ty),
            encode_uri_component(id),
        )
    } else {
        let query = extra
            .iter()
            .map(|(k, v)| format!("{}={}", encode_uri_component(k), encode_uri_component(v)))
            .collect::<Vec<_>>()
            .join("&");
        format!(
            "/{}/{}/{}/{}.json",
            encode_uri_component(resource),
            encode_uri_component(ty),
            encode_uri_component(id),
            query,
        )
    };
    let mut next = transport_url.clone();
    next.set_path(&format!("{base_path}{tail}"));
    valid_url(&next).then_some(next)
}

pub enum AddonFetchError {
    Status(u16),
    Network,
    Malformed,
}

impl AddonFetchError {
    pub fn code(&self) -> &'static str {
        match self {
            Self::Status(_) | Self::Network => "network",
            Self::Malformed => "malformed",
        }
    }
}

pub async fn fetch_addon_json_detailed(
    url: &Url,
    accept_language: Option<&str>,
) -> std::result::Result<serde_json::Value, AddonFetchError> {
    #[cfg(test)]
    if let Ok(fixture) = FIXTURE.try_with(|f| *f) {
        let uri: http::Uri = url.as_str().parse().map_err(|_| AddonFetchError::Network)?;
        let value = fixture(&uri, serde_json::Value::Null);
        if let Some(obj) = value.as_object() {
            if let Some(delay_ms) = obj.get("__fixture_delay_ms").and_then(|v| v.as_u64()) {
                tokio::time::sleep(Duration::from_millis(delay_ms)).await;
            }
            if let Some(status) = obj.get("__fixture_status").and_then(|v| v.as_u64()) {
                return Err(AddonFetchError::Status(status as u16));
            }
            if let Some(body) = obj.get("__fixture_body") {
                return Ok(body.clone());
            }
        }
        return Ok(value);
    }
    if !valid_url(url) {
        return Err(AddonFetchError::Network);
    }
    let mut req = HTTP.with(|c| c.get(url.clone()));
    if let Some(lang) = accept_language.and_then(sanitize_accept_language) {
        if let Ok(val) = HeaderValue::from_str(&lang) {
            req = req.header(ACCEPT_LANGUAGE, val);
        }
    }
    let mut response = req.send().await.map_err(|_| AddonFetchError::Network)?;
    if !response.status().is_success() {
        return Err(AddonFetchError::Status(response.status().as_u16()));
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|_| AddonFetchError::Network)? {
        if bytes.len() + chunk.len() > 8 * 1024 * 1024 {
            return Err(AddonFetchError::Network);
        }
        bytes.extend_from_slice(&chunk);
    }
    serde_json::from_slice(&bytes).map_err(|_| AddonFetchError::Malformed)
}

pub async fn fetch_addon_json(
    url: &Url,
    accept_language: Option<&str>,
) -> crate::Result<serde_json::Value> {
    fetch_addon_json_detailed(url, accept_language)
        .await
        .map_err(|e| e.code())
}

impl Env for Host {
    fn fetch<I: Serialize + Send + 'static, O: for<'a> Deserialize<'a> + Send + 'static>(
        request: Request<I>,
    ) -> TryEnvFuture<O> {
        Box::pin(async move {
            let (parts, body) = request.into_parts();
            #[cfg(test)]
            if let Ok(value) =
                FIXTURE.try_with(|f| f(&parts.uri, serde_json::to_value(&body).unwrap()))
            {
                return serde_json::from_value(value).map_err(|_| EnvError::Serde("fixture".into()));
            }
            let failure = || EnvError::Fetch("network".into());
            let url = Url::parse(&parts.uri.to_string()).map_err(|_| failure())?;
            if !valid_url(&url) {
                return Err(failure());
            }
            let post = parts.method == Method::POST;
            let mut req = HTTP
                .with(|c| c.request(parts.method, url))
                .headers(parts.headers);
            if post {
                req = req.json(&body);
            }
            let mut response = req.send().await.map_err(|_| failure())?;
            if !response.status().is_success() {
                if post && response.status() == 401 {
                    return Err(EnvError::Fetch("expired".into()));
                }
                return Err(failure());
            }
            let mut bytes = Vec::new();
            while let Some(chunk) = response.chunk().await.map_err(|_| failure())? {
                if bytes.len() + chunk.len() > 8 * 1024 * 1024 {
                    return Err(EnvError::Fetch("size".into()));
                }
                bytes.extend_from_slice(&chunk);
            }
            serde_json::from_slice(&bytes).map_err(|_| EnvError::Serde("invalid".into()))
        })
    }
    fn get_storage<T: for<'a> Deserialize<'a> + Send + 'static>(
        _: &str,
    ) -> TryEnvFuture<Option<T>> {
        Box::pin(async { Err(EnvError::StorageUnavailable) })
    }
    fn set_storage<T: Serialize>(_: &str, _: Option<&T>) -> TryEnvFuture<()> {
        Box::pin(async { Err(EnvError::StorageUnavailable) })
    }
    fn exec_concurrent<F: Future<Output = ()> + Send + 'static>(future: F) {
        spawn_with_env(future);
    }
    fn exec_sequential<F: Future<Output = ()> + Send + 'static>(future: F) {
        static WRITE: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
        Self::exec_concurrent(async move {
            let _guard = WRITE.lock().await;
            future.await;
        });
    }
    fn now() -> DateTime<Utc> {
        Utc::now()
    }
    fn flush_analytics() -> EnvFuture<'static, ()> {
        Box::pin(async {})
    }
    fn client_info() -> ClientInfo {
        ClientInfo::default()
    }
    fn analytics_context(_: &Ctx, _: &StreamingServer, _: &str) -> serde_json::Value {
        serde_json::Value::Null
    }
    #[cfg(debug_assertions)]
    fn log(_: String) {}
}
