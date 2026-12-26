use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-changed=resources/luma.ico");
    println!("cargo:rerun-if-changed=resources/luma.manifest");
    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }

    let version = env::var("CARGO_PKG_VERSION").expect("Cargo version");
    let numeric_version = format!(
        "{},{},{},0",
        env::var("CARGO_PKG_VERSION_MAJOR").unwrap(),
        env::var("CARGO_PKG_VERSION_MINOR").unwrap(),
        env::var("CARGO_PKG_VERSION_PATCH").unwrap()
    );
    let resources = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap()).join("resources");
    let icon = resources
        .join("luma.ico")
        .to_string_lossy()
        .replace('\\', "/");
    let manifest = resources
        .join("luma.manifest")
        .to_string_lossy()
        .replace('\\', "/");
    let script = format!(
        r#"
1 ICON "{icon}"
1 24 "{manifest}"
1 VERSIONINFO
FILEVERSION {numeric_version}
PRODUCTVERSION {numeric_version}
FILEFLAGSMASK 0x3fL
FILEFLAGS 0
FILEOS 0x40004L
FILETYPE 0x1L
FILESUBTYPE 0
BEGIN
    BLOCK "StringFileInfo"
    BEGIN
        BLOCK "040904B0"
        BEGIN
            VALUE "CompanyName", "Luma\0"
            VALUE "FileDescription", "Luma focus timer\0"
            VALUE "FileVersion", "{version}\0"
            VALUE "InternalName", "Luma\0"
            VALUE "OriginalFilename", "Luma.exe\0"
            VALUE "ProductName", "Luma\0"
            VALUE "ProductVersion", "{version}\0"
        END
    END
    BLOCK "VarFileInfo"
    BEGIN
        VALUE "Translation", 0x0409, 1200
    END
END
"#
    );
    let resource_path = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("luma.rc");
    fs::write(&resource_path, script).expect("Write Windows resource script");
    embed_resource::compile_for(resource_path, ["luma-windows"], embed_resource::NONE)
        .manifest_required()
        .expect("Compile Luma Windows resources");
}
