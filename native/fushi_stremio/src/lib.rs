//! One serialized command lane per Dart worker. Only cancellation is cross-thread.
mod env;
mod session;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    ffi::{CStr, CString, c_char},
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{
        LazyLock, Mutex,
        atomic::{AtomicU64, Ordering},
    },
};
use tokio::sync::watch;

type Result<T> = std::result::Result<T, &'static str>;
static NEXT: AtomicU64 = AtomicU64::new(1);
static CANCEL: LazyLock<Mutex<HashMap<u64, watch::Sender<u64>>>> = LazyLock::new(Default::default);

pub struct Worker {
    id: u64,
    runtime: tokio::runtime::Runtime,
    client: reqwest::Client,
    session: session::Session,
    cancel: watch::Receiver<u64>,
}

impl Worker {
    fn new() -> Result<Self> {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|_| "runtime")?;
        let client = env::client()?;
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        let (tx, cancel) = watch::channel(0);
        CANCEL.lock().map_err(|_| "runtime")?.insert(id, tx);
        Ok(Self {
            id,
            runtime,
            client,
            session: session::Session::default(),
            cancel,
        })
    }
    fn run(&mut self, bytes: &[u8]) -> Result<Value> {
        if bytes.len() > 8 * 1024 * 1024 {
            return Err("size");
        }
        let req: Value = serde_json::from_slice(bytes).map_err(|_| "invalid")?;
        let op = req["op"].as_str().ok_or("command")?;
        if op == "init" {
            return Ok(json!({"id":self.id,"abi":1}));
        }
        let read = matches!(
            op,
            "browse"
                | "search"
                | "streams"
                | "subtitles"
                | "meta"
                | "streams_start"
                | "streams_next"
                | "subtitles_start"
                | "subtitles_next"
                | "search_start"
                | "search_next"
                | "shelves_start"
                | "shelves_next"
        );
        if read && req["generation"].as_u64() != Some(*self.cancel.borrow_and_update()) {
            if let Some(job_id) = req["job"].as_u64() {
                self.session.abort_job(job_id);
            }
            return Err("cancelled");
        }
        let result = self.runtime.block_on(env::HTTP.scope(self.client.clone(), async {
            tokio::select! {
                biased;
                _ = self.cancel.changed(), if read => Err("cancelled"),
                result = self.session.dispatch(op, &req) => result,
            }
        }));
        if result == Err("cancelled") {
            if let Some(job_id) = req["job"].as_u64() {
                self.session.abort_job(job_id);
            }
        }
        result
    }
}
impl Drop for Worker {
    fn drop(&mut self) {
        if let Ok(mut map) = CANCEL.lock() {
            map.remove(&self.id);
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn fs_open() -> *mut Worker {
    catch_unwind(Worker::new)
        .ok()
        .and_then(|r| r.ok())
        .map_or(std::ptr::null_mut(), |w| Box::into_raw(Box::new(w)))
}

#[unsafe(no_mangle)]
pub extern "C" fn fs_cancel(id: u64, generation: u64) {
    if let Ok(map) = CANCEL.lock() {
        if let Some(tx) = map.get(&id) {
            tx.send_replace(generation);
        }
    }
}

/// # Safety
/// Worker is exclusively owned by the calling isolate. Input is a valid C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fs_call(worker: *mut Worker, input: *const c_char) -> *mut c_char {
    let reply = catch_unwind(AssertUnwindSafe(|| {
        if worker.is_null() || input.is_null() {
            return Err("invalid");
        }
        unsafe { (&mut *worker).run(CStr::from_ptr(input).to_bytes()) }
    }))
    .unwrap_or(Err("internal"));
    let output = match reply {
        Ok(value) => json!({"data":value}),
        Err(code) => json!({"error":code}),
    };
    CString::new(output.to_string()).map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// Pass the non-null result of fs_call once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fs_free(value: *mut c_char) {
    unsafe { drop(CString::from_raw(value)) }
}

/// # Safety
/// Pass the live result of fs_open once with no pending calls.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn fs_close(worker: *mut Worker) {
    unsafe { drop(Box::from_raw(worker)) }
}
