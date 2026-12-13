//! Core network environment. Only resource and account futures run here.
//! The full model runtime, file buckets and analytics are intentionally absent.
use chrono::{DateTime, Utc};
use http::{Method, Request};
use serde::{Deserialize, Serialize};
use std::{future::Future, time::Duration};
use stremio_core::{
    models::{ctx::Ctx, streaming_server::StreamingServer},
    runtime::{Env, EnvError, EnvFuture, TryEnvFuture},
    types::remote_config::ClientInfo,
};
use url::Url;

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
    reqwest::Client::builder()
        .https_only(true)
        .redirect(redirect)
        .timeout(Duration::from_secs(25))
        .pool_max_idle_per_host(2)
        .pool_idle_timeout(Duration::from_secs(30))
        .user_agent("Fushi-Stremio/0.1")
        .build()
        .map_err(|_| "client")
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
    let trimmed = raw.trim();
    let rewritten = if trimmed
        .get(..10)
        .is_some_and(|prefix| prefix.eq_ignore_ascii_case("stremio://"))
    {
        format!("https://{}", &trimmed[10..])
    } else {
        trimmed.to_owned()
    };
    let url = Url::parse(&rewritten).ok()?;
    (valid_url(&url) && url.path().ends_with("/manifest.json")).then_some(url)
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
        tokio::spawn(HTTP.scope(HTTP.with(Clone::clone), future));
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
