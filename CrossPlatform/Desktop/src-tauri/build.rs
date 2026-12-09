fn main() {
    let path = "../../../Resources/Info.plist";
    println!("cargo:rerun-if-changed={path}");
    let info = plist::Value::from_file(path).expect("read native app version metadata");
    let version = info.as_dictionary()
        .and_then(|dict| dict.get("SavePilotReleaseTag"))
        .and_then(|tag| tag.as_string())
        .and_then(|tag| tag.strip_prefix('v'))
        .expect("SavePilotReleaseTag must be a version tag starting with v");
    println!("cargo:rustc-env=SAVEPILOT_RELEASE_VERSION={version}");
    tauri_build::build()
}
