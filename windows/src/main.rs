#![cfg_attr(target_os = "windows", windows_subsystem = "windows")]

#[cfg(windows)]
mod crystal;
#[cfg(windows)]
mod crystal_view;
#[cfg(windows)]
mod history;
#[cfg(windows)]
mod hotkeys;
#[cfg(windows)]
mod projects;
#[cfg(windows)]
mod renderer;
#[cfg(windows)]
mod settings;
#[cfg(windows)]
mod system;
#[cfg(windows)]
mod tray;
#[cfg(windows)]
mod ui;
#[cfg(windows)]
mod window;
#[cfg(windows)]
mod workspace;

#[cfg(windows)]
fn main() {
    let mut args = std::env::args_os().skip(1);
    if args
        .next()
        .is_some_and(|argument| argument == "--verify-release")
    {
        let result = tray::verify_release();
        let outcome = match &result {
            Ok(()) => format!(
                "Luma {}: Windows release self-check passed (timer, SQLite, independent windows, navigation and rendering).\n",
                env!("CARGO_PKG_VERSION")
            ),
            Err(error) => format!("Luma release self-check failed: {error}\n"),
        };
        if let Some(report) = args.next() {
            if std::fs::write(report, outcome).is_err() {
                std::process::exit(2);
            }
        }
        std::process::exit(i32::from(result.is_err()));
    }
    if let Err(error) = tray::run() {
        tray::show_error(&error.to_string());
        std::process::exit(1);
    }
}

#[cfg(not(windows))]
fn main() {
    eprintln!("Luma's native tray is available on Windows.");
}
