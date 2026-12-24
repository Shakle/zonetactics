//! Platform checks for game manifests which may describe a Windows install.
use std::fs::File;
use std::io::Read;
use std::path::Path;

pub fn is_macos_binary_magic(magic: [u8; 4]) -> bool {
  matches!(magic,
    [0xce, 0xfa, 0xed, 0xfe] | [0xcf, 0xfa, 0xed, 0xfe] |
    [0xfe, 0xed, 0xfa, 0xce] | [0xfe, 0xed, 0xfa, 0xcf] |
    [0xca, 0xfe, 0xba, 0xbe] | [0xbe, 0xba, 0xfe, 0xca] |
    [0xca, 0xfe, 0xba, 0xbf] | [0xbf, 0xba, 0xfe, 0xca])
}

pub fn is_native_engine(path: &Path) -> bool {
  if cfg!(windows) {
    return path.is_file();
  }
  let Ok(mut file) = File::open(path) else { return false };
  let mut magic = [0; 4];
  if file.read_exact(&mut magic).is_err() { return false; }
  if cfg!(target_os = "macos") {
    is_macos_binary_magic(magic)
  } else {
    magic == [0x7f, b'E', b'L', b'F']
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn macos_accepts_thin_and_universal_binaries() {
    assert!(is_macos_binary_magic([0xcf, 0xfa, 0xed, 0xfe]));
    assert!(is_macos_binary_magic([0xca, 0xfe, 0xba, 0xbe]));
    assert!(is_macos_binary_magic([0xca, 0xfe, 0xba, 0xbf]));
  }

  #[test]
  fn macos_rejects_windows_linux_and_scripts() {
    assert!(!is_macos_binary_magic([b'M', b'Z', 0, 0]));
    assert!(!is_macos_binary_magic([0x7f, b'E', b'L', b'F']));
    assert!(!is_macos_binary_magic([b'#', b'!', b'/', b'b']));
  }
}
