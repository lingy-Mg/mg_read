//! Windows worker entry. The Flutter supervisor owns the stdio control pipe
//! and child lifetime. Standalone acceptance tools can use authenticated HTTP.
use std::path::PathBuf;
#[tokio::main]
async fn main() {
    let args = std::env::args().collect::<Vec<_>>();
    let value = |flag: &str| {
        args.iter()
            .position(|v| v == flag)
            .and_then(|i| args.get(i + 1))
            .cloned()
    };
    let Some(root) = value("--root") else {
        eprintln!("missing native data root");
        std::process::exit(2)
    };
    let Some(token) = value("--token") else {
        eprintln!("missing native token");
        std::process::exit(2)
    };
    let root = PathBuf::from(root);
    let test_mode = args.iter().any(|a| a == "--test-mode");
    let result = if args.iter().any(|a| a == "--stdio") {
        mgread_native_runtime::serve_stdio(root, token, test_mode).await
    } else {
        mgread_native_runtime::serve(root, token, test_mode, |ready| {
            use std::io::Write;
            println!("{ready}");
            let _ = std::io::stdout().flush();
        })
        .await
    };
    if let Err(e) = result {
        eprintln!("{e}");
        std::process::exit(1)
    }
}
