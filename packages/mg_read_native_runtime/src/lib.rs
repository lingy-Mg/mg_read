//! Independent native worker. Owns its private control channel, immutable
//! catalog and lazy plugin initialization. Plugins own source HTTP,
//! caches and resource listeners; management changes retire this whole worker.
#[cfg(target_os = "android")]
mod android;
pub mod catalog;
mod dispatch;
pub mod error;
mod limits;
mod native;
mod transfer;

use axum::{
    Json, Router,
    extract::{DefaultBodyLimit, State},
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::post,
};
use error::{Error, Result, invalid};
use native::NativePlugin;
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    path::PathBuf,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicUsize, Ordering},
    },
    time::Instant,
};

pub struct Runtime {
    root: PathBuf,
    token: String,
    test_mode: bool,
    started: Instant,
    catalog: Mutex<catalog::Catalog>,
    loaded: Mutex<BTreeMap<String, Arc<NativePlugin>>>,
    initialization_gate: Mutex<()>,
    proxy: Mutex<Option<String>>,
    stopping: AtomicBool,
    recovered: AtomicUsize,
}
impl Runtime {
    fn open(root: PathBuf, token: String, test_mode: bool) -> Result<Arc<Self>> {
        if token.len() < 32 || token.len() > 256 {
            return Err(invalid("Control token must contain at least 32 characters"));
        }
        let catalog = catalog::Catalog::open(root)?;
        let recovered = catalog.recovered;
        Ok(Arc::new(Self {
            root: catalog.root.clone(),
            token,
            test_mode,
            started: Instant::now(),
            catalog: Mutex::new(catalog),
            loaded: Mutex::new(BTreeMap::new()),
            initialization_gate: Mutex::new(()),
            proxy: Mutex::new(None),
            stopping: AtomicBool::new(false),
            recovered: AtomicUsize::new(recovered),
        }))
    }
    fn authorized(&self, headers: &HeaderMap) -> bool {
        !headers.contains_key("origin")
            && headers
                .get("authorization")
                .and_then(|v| v.to_str().ok())
                .is_some_and(|v| v == format!("Bearer {}", self.token))
    }
    fn shutdown(&self) -> Result<()> {
        self.stopping.store(true, Ordering::SeqCst);
        let _gate = self.initialization_gate.lock().unwrap();
        let plugins = self
            .loaded
            .lock()
            .unwrap()
            .values()
            .cloned()
            .collect::<Vec<_>>();
        tokio::runtime::Handle::current().block_on(async {
            let client = reqwest::Client::builder()
                .no_proxy()
                .timeout(std::time::Duration::from_secs(2))
                .build()
                .map_err(|_| invalid("Shutdown client failed"))?;
            let mut jobs = tokio::task::JoinSet::new();
            for plugin in plugins {
                let client = client.clone();
                jobs.spawn(async move { plugin.shutdown(&client).await });
            }
            let mut failed = false;
            while let Some(result) = jobs.join_next().await {
                if !matches!(result, Ok(Ok(()))) {
                    failed = true;
                }
            }
            if failed {
                Err(Error::new(
                    "shutdown_failed",
                    "Plugin did not acknowledge shutdown; worker exit is required",
                ))
            } else {
                Ok(())
            }
        })
    }
}
#[derive(Deserialize)]
struct Rpc {
    method: String,
    #[serde(default)]
    params: Value,
}
async fn rpc(
    State(runtime): State<Arc<Runtime>>,
    headers: HeaderMap,
    Json(request): Json<Rpc>,
) -> Response {
    if !runtime.authorized(&headers) {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    let result = tokio::task::spawn_blocking(move || control_envelope(&runtime, request))
        .await
        .unwrap_or_else(|_| {
            Error::new("runtime_error", "Native management task failed").envelope()
        });
    Json(result).into_response()
}

fn control_envelope(runtime: &Arc<Runtime>, request: Rpc) -> Value {
    if !request.params.is_object() {
        return invalid("Invalid control request").envelope();
    }
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        dispatch::control(runtime, &request.method, &request.params)
    }))
    .unwrap_or_else(|_| Err(Error::new("runtime_error", "Native management call failed")))
    {
        Ok(value) => json!({"ok":true,"result":value}),
        Err(e) => e.envelope(),
    }
}
pub async fn serve(
    root: PathBuf,
    token: String,
    test_mode: bool,
    ready: impl FnOnce(Value),
) -> Result<()> {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let port = listener.local_addr()?.port();
    let runtime = Runtime::open(root, token.clone(), test_mode)?;
    let router = Router::new()
        .route("/rpc", post(rpc))
        .layer(DefaultBodyLimit::max(
            crate::limits::PLUGIN_ARCHIVE_BYTES * 2,
        ))
        .with_state(runtime);
    ready(json!({"port":port,"token":token,"runtimeKind":"native-rust"}));
    axum::serve(listener, router).await.map_err(Into::into)
}

/// The Windows app supplies private inherited handles and owns termination.
/// Request IDs correlate concurrent management calls. Plugin content keeps
/// its own HTTP lifecycle.
pub async fn serve_stdio(root: PathBuf, token: String, test_mode: bool) -> Result<()> {
    use std::io::{BufRead, Read, Write};

    #[derive(Deserialize)]
    struct PipeRequest {
        id: u64,
        #[serde(flatten)]
        rpc: Rpc,
    }

    const MAX_FRAME: usize = crate::limits::PLUGIN_ARCHIVE_BYTES * 2;
    let runtime = Runtime::open(root, token.clone(), test_mode)?;
    tokio::task::spawn_blocking(move || {
        let write_frame = |value: &Value| -> Result<()> {
            let mut bytes = serde_json::to_vec(value)?;
            if bytes.len() > MAX_FRAME {
                return Err(Error::new(
                    "response_too_large",
                    "Native control frame exceeds its size limit",
                ));
            }
            bytes.push(b'\n');
            let mut stdout = std::io::stdout().lock();
            stdout.write_all(&bytes)?;
            stdout.flush()?;
            Ok(())
        };
        write_frame(&json!({"token":token,"runtimeKind":"native-rust","transport":"stdio"}))?;
        let mut stdin = std::io::stdin().lock();
        let mut frame = Vec::new();
        loop {
            frame.clear();
            if stdin
                .by_ref()
                .take((MAX_FRAME + 1) as u64)
                .read_until(b'\n', &mut frame)?
                == 0
            {
                return Ok(());
            }
            if frame.last() != Some(&b'\n') {
                return Err(invalid("Invalid native control frame"));
            }
            let request: PipeRequest = serde_json::from_slice(&frame)?;
            let runtime = runtime.clone();
            tokio::task::spawn_blocking(move || {
                let response = control_envelope(&runtime, request.rpc);
                if let Err(error) = write_frame(&json!({"id":request.id,"response":response})) {
                    if write_frame(&json!({"id":request.id,"response":error.envelope()})).is_err() {
                        eprintln!("The native control pipe could not be written.");
                        std::process::exit(1);
                    }
                }
            });
        }
    })
    .await
    .map_err(|_| Error::new("runtime_error", "Native management pipe failed"))?
}
