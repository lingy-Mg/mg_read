//! Native-only immutable installations and atomic catalog. The catalog owns state;
//! pending removal/version changes are committed only before libraries are loaded.
//! A same-version platform subset may be reimported when its binary hash and
//! metadata match; the installed portable archive remains unchanged.
use crate::error::{Error, Result, invalid};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, HashSet},
    fmt::Write as _,
    fs,
    io::{Cursor, Read},
    path::{Component, Path, PathBuf},
};

pub const MAX_ARCHIVE: usize = crate::limits::PLUGIN_ARCHIVE_BYTES;
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Target {
    pub path: String,
    pub sha256: String,
}
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Manifest {
    pub format: String,
    pub engine: String,
    pub abi: u32,
    pub id: String,
    pub name: String,
    pub version: String,
    pub description: String,
    /// Optional display metadata; older archives and stored installs may omit it.
    #[serde(default)]
    pub source_url: Option<String>,
    pub content_kinds: Vec<String>,
    pub capabilities: Vec<String>,
    pub targets: BTreeMap<String, Target>,
    /// Source-declared adult-content marker; absent in older manifests.
    #[serde(default)]
    pub r18: bool,
    /// Source availability restricts discovery/search, independently of loading.
    #[serde(default = "available_source_state")]
    pub source_state: String,
    #[serde(default)]
    pub source_state_reason: Option<String>,
}

fn available_source_state() -> String {
    "available".into()
}

fn normalize_source_url(value: &str) -> Option<String> {
    let mut url = url::Url::parse(value.trim()).ok()?;
    if !["http", "https"].contains(&url.scheme())
        || url.host_str().is_none_or(|host| {
            host.is_empty()
                || host == "localhost"
                || host.ends_with(".localhost")
                || host.ends_with(".local")
        })
        || !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return None;
    }
    if url.path() != "/" {
        let path = url.path().trim_end_matches('/').to_owned();
        url.set_path(&path);
    }
    Some(url.to_string())
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Entry {
    pub manifest: Manifest,
    pub enabled: bool,
    #[serde(default)]
    pub pending: Option<Manifest>,
    #[serde(default)]
    pub removing: bool,
    #[serde(default)]
    pub loading: bool,
}
pub struct Catalog {
    pub root: PathBuf,
    pub entries: BTreeMap<String, Entry>,
    pub recovered: usize,
}
pub fn target() -> &'static str {
    if cfg!(target_os = "android") {
        if cfg!(target_arch = "aarch64") {
            "android-arm64-v8a"
        } else if cfg!(target_arch = "arm") {
            "android-armeabi-v7a"
        } else {
            "android-x86_64"
        }
    } else {
        "windows-x86_64"
    }
}

fn same_installed_build(stored: &Manifest, incoming: &Manifest) -> bool {
    let mut stored_metadata = stored.clone();
    let mut incoming_metadata = incoming.clone();
    stored_metadata.targets.clear();
    incoming_metadata.targets.clear();
    stored_metadata == incoming_metadata
        && stored.targets.get(target()) == incoming.targets.get(target())
        && incoming
            .targets
            .iter()
            .all(|(name, binary)| stored.targets.get(name).is_none_or(|known| known == binary))
}
pub fn hash(bytes: &[u8]) -> String {
    let mut hex = String::with_capacity(64);
    for byte in Sha256::digest(bytes) {
        write!(&mut hex, "{byte:02x}").expect("writing to a String cannot fail");
    }
    hex
}
/// Existing public transfer envelopes use IEEE CRC32; binary manifests use SHA256.
pub fn transfer_checksum(bytes: &[u8]) -> String {
    let mut crc = !0u32;
    for &byte in bytes {
        crc ^= byte as u32;
        for _ in 0..8 {
            crc = (crc >> 1) ^ (0xedb88320 & 0u32.wrapping_sub(crc & 1));
        }
    }
    format!("{:08x}", !crc)
}
pub fn safe_name(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 160
        && s != "."
        && s != ".."
        && s.bytes()
            .all(|c| c.is_ascii_alphanumeric() || b"._-".contains(&c))
}
pub fn safe_relative(s: &str) -> bool {
    !s.is_empty()
        && !s.contains('\\')
        && !s.contains(':')
        && Path::new(s)
            .components()
            .all(|c| matches!(c, Component::Normal(_)))
}
pub fn atomic_write(path: &Path, bytes: &[u8]) -> Result<()> {
    let parent = path
        .parent()
        .ok_or_else(|| invalid("Missing parent directory"))?;
    fs::create_dir_all(parent)?;
    let tmp = path.with_extension(format!("tmp-{}", std::process::id()));
    {
        use std::io::Write;
        let mut f = fs::File::create(&tmp)?;
        f.write_all(bytes)?;
        f.sync_all()?;
    }
    fs::rename(tmp, path)?;
    Ok(())
}
impl Catalog {
    pub fn open(root: PathBuf) -> Result<Self> {
        fs::create_dir_all(&root)?;
        let root = root.canonicalize()?;
        let entries = match fs::read(root.join("catalog.json")) {
            Ok(bytes) => serde_json::from_slice(&bytes)?,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => BTreeMap::new(),
            Err(e) => return Err(e.into()),
        };
        let mut c = Self {
            root,
            entries,
            recovered: 0,
        };
        let removing = c
            .entries
            .iter()
            .filter(|(_, e)| e.removing)
            .map(|(id, _)| id.clone())
            .collect::<Vec<_>>();
        for id in removing {
            c.remove_files(&id)?;
            c.entries.remove(&id);
        }
        // A crash while initializing foreign code quarantines that source.
        for entry in c.entries.values_mut() {
            if entry.loading
                || (entry.enabled
                    && entry.pending.as_ref().unwrap_or(&entry.manifest).abi
                        != mgread_native_abi::ABI_VERSION)
            {
                entry.enabled = false;
                entry.loading = false;
                c.recovered += 1;
            }
        }
        // Only immutable files are inspected here. A pending invalid ABI is rejected
        // by the first explicit load, while the prior version remains installed.
        c.save()?;
        // No library is loaded at this boundary. Keep current/pending only;
        // failed candidates and superseded versions cannot retain DLL locks.
        for id in c.entries.keys() {
            c.prune_versions(id)?;
        }
        Ok(c)
    }
    pub fn save(&self) -> Result<()> {
        self.write_entries(&self.entries)
    }
    fn write_entries(&self, entries: &BTreeMap<String, Entry>) -> Result<()> {
        atomic_write(
            &self.root.join("catalog.json"),
            &serde_json::to_vec(entries)?,
        )
    }
    /// The worker holds its catalog mutex across preparation and publication.
    /// Failed user operations must never be published by a later unrelated save.
    pub(crate) fn commit_change(
        &mut self,
        change: impl FnOnce(&mut BTreeMap<String, Entry>),
    ) -> Result<()> {
        let mut next = self.entries.clone();
        change(&mut next);
        self.write_entries(&next)?;
        self.entries = next;
        Ok(())
    }
    pub fn versions(&self, id: &str) -> PathBuf {
        self.root.join("plugins").join(id).join("versions")
    }
    pub fn library(&self, m: &Manifest) -> Result<PathBuf> {
        let t = m
            .targets
            .get(target())
            .ok_or_else(|| Error::new("unsupported", "Plugin has no binary for this platform"))?;
        let version = self.versions(&m.id).join(&m.version);
        let library = version.join(&t.path);
        if !library.is_file() {
            // Android can select another ABI after an APK update. The immutable
            // package contains every supported target; recover only the missing
            // current target, preserving the catalog, version and private data.
            let mut archive_bytes = Vec::new();
            fs::File::open(version.join("source.mgplugin"))?
                .take(MAX_ARCHIVE as u64 + 1)
                .read_to_end(&mut archive_bytes)?;
            if archive_bytes.len() > MAX_ARCHIVE {
                return Err(invalid("Stored plugin archive is too large"));
            }
            let mut archive = zip::ZipArchive::new(Cursor::new(archive_bytes))
                .map_err(|_| invalid("Invalid stored plugin ZIP"))?;
            let mut bytes = Vec::new();
            archive
                .by_name(&t.path)
                .map_err(|_| invalid("Stored package has no target binary"))?
                .take(crate::limits::PLUGIN_ARCHIVE_ENTRY_BYTES as u64 + 1)
                .read_to_end(&mut bytes)?;
            if bytes.len() > crate::limits::PLUGIN_ARCHIVE_ENTRY_BYTES
                || hash(&bytes) != t.sha256.to_lowercase()
            {
                return Err(invalid("Stored target checksum mismatch"));
            }
            atomic_write(&library, &bytes)?;
        }
        Ok(library)
    }
    pub fn validate_manifest(m: &Manifest) -> Result<()> {
        if m.format != "mgread-native"
            || m.engine != "native"
            || m.abi != mgread_native_abi::ABI_VERSION
            || !safe_name(&m.id)
            || !safe_name(&m.version)
            || semver::Version::parse(&m.version).is_err()
            || m.name.is_empty()
            || m.name.len() > 256
            || m.description.len() > 960
            || m.source_url
                .as_deref()
                .is_some_and(|value| normalize_source_url(value).as_deref() != Some(value))
            || !["available", "disabled", "invalid"].contains(&m.source_state.as_str())
            || m.source_state_reason
                .as_ref()
                .is_some_and(|reason| reason.trim().is_empty() || reason.chars().count() > 240)
            || m.content_kinds.is_empty()
            || m.content_kinds.len() > 4
            || m.content_kinds
                .iter()
                .any(|k| !["novel", "manga", "audio", "video"].contains(&k.as_str()))
            || m.content_kinds.iter().collect::<HashSet<_>>().len() != m.content_kinds.len()
            || m.targets.is_empty()
            || m.targets.len() > 3
        {
            return Err(invalid("Unsupported native manifest"));
        }
        for (name, t) in &m.targets {
            if ![
                "windows-x86_64",
                "android-arm64-v8a",
                "android-armeabi-v7a",
                "android-x86_64",
            ]
            .contains(&name.as_str())
                || !safe_relative(&t.path)
                || t.sha256.len() != 64
                || !t.sha256.bytes().all(|c| c.is_ascii_hexdigit())
            {
                return Err(invalid("Invalid native target"));
            }
        }
        if !m.targets.contains_key(target()) {
            return Err(Error::new("unsupported", "Plugin target is unavailable"));
        }
        Ok(())
    }
    pub fn install(&mut self, bytes: &[u8], expected: Option<(&str, &str)>) -> Result<Manifest> {
        if bytes.len() > MAX_ARCHIVE {
            return Err(invalid("Plugin archive is too large"));
        }
        let mut archive =
            zip::ZipArchive::new(Cursor::new(bytes)).map_err(|_| invalid("Invalid plugin ZIP"))?;
        if archive.len() > 16 {
            return Err(invalid("Too many archive entries"));
        }
        let mut seen = HashSet::new();
        let mut expanded = 0u64;
        for i in 0..archive.len() {
            let f = archive
                .by_index(i)
                .map_err(|_| invalid("Invalid archive entry"))?;
            let name = f
                .name()
                .map_err(|_| invalid("Invalid archive entry name"))?;
            if !safe_relative(&name)
                || !seen.insert(name.into_owned())
                || f.is_dir()
                || f.unix_mode().is_some_and(|m| m & 0o170000 == 0o120000)
            {
                return Err(invalid("Unsafe archive entry"));
            }
            expanded = expanded
                .checked_add(f.size())
                .ok_or_else(|| invalid("Archive size overflow"))?;
            if expanded > MAX_ARCHIVE as u64 {
                return Err(invalid("Expanded archive is too large"));
            }
        }
        let mut raw = Vec::new();
        archive
            .by_name("manifest.json")
            .map_err(|_| invalid("Missing native manifest"))?
            .take(65537)
            .read_to_end(&mut raw)?;
        if raw.len() > 65536 {
            return Err(invalid("Manifest is too large"));
        }
        let manifest: Manifest = serde_json::from_slice(&raw)?;
        Self::validate_manifest(&manifest)?;
        if expected.is_some_and(|(id, version)| manifest.id != id || manifest.version != version) {
            return Err(invalid(
                "Transfer metadata does not match the native manifest",
            ));
        }
        let selected = manifest.targets.get(target()).unwrap();
        let mut binary = Vec::new();
        for t in manifest.targets.values() {
            let mut data = Vec::new();
            archive
                .by_name(&t.path)
                .map_err(|_| invalid("Missing target binary"))?
                .take(crate::limits::PLUGIN_ARCHIVE_ENTRY_BYTES as u64 + 1)
                .read_to_end(&mut data)?;
            if data.len() > crate::limits::PLUGIN_ARCHIVE_ENTRY_BYTES
                || hash(&data) != t.sha256.to_lowercase()
            {
                return Err(invalid("Native binary checksum mismatch"));
            }
            if t.path == selected.path {
                binary = data;
            }
        }
        let version_dir = self.versions(&manifest.id).join(&manifest.version);
        let installed = version_dir.try_exists()?;
        if installed {
            let stored: Manifest =
                serde_json::from_slice(&fs::read(version_dir.join("manifest.json"))?)?;
            // A LAN transfer may carry just this platform's targets. Treat it
            // as the same immutable build when metadata and every common
            // binary hash agree; retain the richer stored archive unchanged.
            if !same_installed_build(&stored, &manifest) {
                return Err(invalid("Installed versions are immutable"));
            }
        } else {
            let stage = self.versions(&manifest.id).join(format!(
                ".stage-{}-{}",
                std::process::id(),
                manifest.version
            ));
            if stage.exists() {
                fs::remove_dir_all(&stage)?;
            }
            fs::create_dir_all(&stage)?;
            let staged = (|| -> Result<()> {
                atomic_write(&stage.join(&selected.path), &binary)?;
                atomic_write(&stage.join("manifest.json"), &raw)?;
                atomic_write(&stage.join("source.mgplugin"), bytes)?;
                fs::rename(&stage, &version_dir)?;
                Ok(())
            })();
            if let Err(error) = staged {
                let _ = fs::remove_dir_all(&stage);
                return Err(error);
            }
        }
        // Installation validates bytes and metadata only. Disabled libraries
        // must never execute constructors or ABI entry points during import.
        let result = self.commit_change(|entries| {
            entries
                .entry(manifest.id.clone())
                .and_modify(|entry| {
                    if entry.manifest.version != manifest.version {
                        entry.pending = Some(manifest.clone());
                    }
                    entry.removing = false;
                })
                .or_insert_with(|| Entry {
                    manifest: manifest.clone(),
                    enabled: true,
                    pending: None,
                    removing: false,
                    loading: false,
                });
        });
        if result.is_err() && !installed {
            // Only this import's new version is disposable. Never touch an
            // existing same-version archive or the source's private data.
            let _ = fs::remove_dir_all(&version_dir);
        }
        result?;
        Ok(manifest)
    }
    pub fn projection(&self, e: &Entry) -> Value {
        let m = &e.manifest;
        json!({"id":m.id,"name":m.name,"displayName":m.name,"description":m.description,"iconUrl":null,
               "activeVersion":m.version,"pendingVersion":e.pending.as_ref().map(|p|&p.version),"enabled":e.enabled,
               "status":if e.enabled {"active"}else{"disabled"},"contentKinds":m.content_kinds,"r18":m.r18,"sourceUrl":m.source_url,"sourceState":m.source_state,"sourceStateReason":m.source_state_reason,"engine":"native"})
    }
    pub fn list(&self) -> Value {
        Value::Array(
            self.entries
                .values()
                .filter(|e| !e.removing)
                .map(|e| self.projection(e))
                .collect(),
        )
    }
    pub fn entry(&self, id: &str) -> Result<&Entry> {
        self.entries
            .get(id)
            .filter(|e| !e.removing)
            .ok_or_else(|| Error::new("plugin_not_found", "Native plugin is not installed"))
    }
    fn prune_versions(&self, id: &str) -> Result<()> {
        if !safe_name(id) {
            return Err(invalid("Invalid plugin identifier"));
        }
        let entry = &self.entries[id];
        let directory = self.versions(id);
        if !directory.is_dir() {
            return Ok(());
        }
        for child in fs::read_dir(directory)? {
            let child = child?;
            let name = child.file_name();
            let Some(name) = name.to_str() else {
                continue;
            };
            if name == entry.manifest.version
                || entry.pending.as_ref().is_some_and(|m| m.version == name)
            {
                continue;
            }
            if child.file_type()?.is_dir() && safe_name(name) {
                fs::remove_dir_all(child.path())?;
            }
        }
        Ok(())
    }
    fn remove_files(&self, id: &str) -> Result<()> {
        if !safe_name(id) {
            return Err(invalid("Invalid plugin identifier"));
        }
        let p = self.root.join("plugins").join(id);
        if p.exists() {
            fs::remove_dir_all(p)?;
        }
        Ok(())
    }
}
pub fn usage(path: &Path) -> Result<(u64, u64)> {
    if !path.exists() {
        return Ok((0, 0));
    }
    let metadata = fs::symlink_metadata(path)?;
    if metadata.file_type().is_symlink() {
        return Err(invalid("Symlink in native storage"));
    }
    if metadata.is_file() {
        return Ok((metadata.len(), 1));
    }
    let (mut bytes, mut files) = (0, 0);
    for item in fs::read_dir(path)? {
        let (b, f) = usage(&item?.path())?;
        bytes += b;
        files += f;
    }
    Ok((bytes, files))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn manifest_hash_is_lowercase_and_zero_padded() {
        assert_eq!(
            hash(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }
    #[test]
    fn r18_defaults_false_for_older_manifests() {
        let without = r#"{"format":"mgread-native","engine":"native","abi":3,"id":"org.mgread.alice","name":"Alice","version":"0.1.0","description":"","contentKinds":["novel"],"capabilities":["search"],"targets":{}}"#;
        assert!(!serde_json::from_str::<Manifest>(without).unwrap().r18);
        assert_eq!(
            serde_json::from_str::<Manifest>(without)
                .unwrap()
                .source_state,
            "available"
        );
        let with = without.replace("\"targets\":{}", "\"targets\":{},\"r18\":true");
        assert!(serde_json::from_str::<Manifest>(&with).unwrap().r18);
    }
    #[test]
    fn rejects_path_escapes() {
        for p in ["../x", "/x", "C:/x", "x\\y", "."] {
            assert!(!safe_relative(p), "{p}");
        }
        assert!(safe_relative("android-x86_64/libsource.so"));
    }
    #[test]
    fn source_homepage_is_optional_but_supplied_urls_are_validated() {
        let mut manifest: Manifest = serde_json::from_value(json!({
            "format":"mgread-native", "engine":"native", "abi":mgread_native_abi::ABI_VERSION,
            "id":"org.mgread.legacy", "name":"Legacy", "version":"1.0.0", "description":"",
            "contentKinds":["novel"], "capabilities":["search"],
            "targets":{target():{"path":"native/source.dll", "sha256":"a".repeat(64)},
                "android-armeabi-v7a":{"path":"native/armv7/source.so", "sha256":"b".repeat(64)}}
        }))
        .unwrap();
        assert!(Catalog::validate_manifest(&manifest).is_ok());
        for state in ["available", "disabled", "invalid"] {
            manifest.source_state = state.into();
            assert!(Catalog::validate_manifest(&manifest).is_ok());
        }
        manifest.source_state = "unknown".into();
        assert!(Catalog::validate_manifest(&manifest).is_err());
        manifest.source_state = "available".into();
        manifest.source_state_reason = Some(" ".into());
        assert!(Catalog::validate_manifest(&manifest).is_err());
        manifest.source_state_reason = None;
        manifest.source_url = Some("https://source.example/".into());
        assert!(Catalog::validate_manifest(&manifest).is_ok());
        for invalid_url in [
            "",
            "javascript:alert(1)",
            "http://localhost/",
            "https://source.example/?q=x",
        ] {
            manifest.source_url = Some(invalid_url.into());
            assert!(Catalog::validate_manifest(&manifest).is_err());
        }
    }
    #[test]
    fn identifiers_are_components() {
        for p in ["..", ".", "a/b", "", "a:b"] {
            assert!(!safe_name(p));
        }
        assert!(safe_name("org.mgread.alice"));
    }
    #[test]
    fn platform_subset_is_the_same_installed_build() {
        let selected = Target {
            path: "native/current/source.dll".into(),
            sha256: "a".repeat(64),
        };
        let other = Target {
            path: "native/other/source.so".into(),
            sha256: "b".repeat(64),
        };
        let manifest = Manifest {
            format: "mgread-native".into(),
            engine: "native".into(),
            abi: mgread_native_abi::ABI_VERSION,
            id: "org.mgread.alice".into(),
            name: "Alice".into(),
            version: "0.1.0".into(),
            description: String::new(),
            source_url: Some("https://alice.example/".into()),
            content_kinds: vec!["novel".into()],
            capabilities: vec!["search".into()],
            targets: BTreeMap::from([(target().into(), selected.clone()), ("other".into(), other)]),
            r18: false,
            source_state: available_source_state(),
            source_state_reason: None,
        };
        let mut subset = manifest.clone();
        subset.targets.retain(|name, _| name == target());
        assert!(same_installed_build(&manifest, &subset));
        subset.targets.get_mut(target()).unwrap().sha256 = "c".repeat(64);
        assert!(!same_installed_build(&manifest, &subset));
        subset = manifest.clone();
        subset.version = "0.1.1".into();
        assert!(!same_installed_build(&manifest, &subset));
    }
}
