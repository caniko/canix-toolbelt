//! Polling mitigation for browser DMA-BUF leaks and host GPU memory pressure.
#![forbid(unsafe_code)]

#[cfg(target_os = "linux")]
fn main() -> std::process::ExitCode {
    use canix_toolbelt::browser_gpu_guard::{self, BrowserGpuGuardArgs};
    use clap::Parser;

    let args = BrowserGpuGuardArgs::parse();
    browser_gpu_guard::run(&args)
}

#[cfg(not(target_os = "linux"))]
fn main() -> std::process::ExitCode {
    eprintln!("browser-gpu-guard requires Linux");
    std::process::ExitCode::FAILURE
}
