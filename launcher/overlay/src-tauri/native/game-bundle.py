"""Launch the selected engine with its own Dock identity, keeping the runtime CWD."""
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile


def prepare(engine, icon):
    runtime = engine.parent.parent
    app = runtime / "Global War.app"
    binary = Path("Contents/MacOS/xr_3da")
    info = plistlib.dumps(dict(CFBundleName="Global War", CFBundleDisplayName="Global War",
                              CFBundleExecutable=binary.name, CFBundleIconFile="icon.icns",
                              CFBundleIdentifier="com.ruut.stalker.globalwar.game",
                              CFBundlePackageType="APPL", CFBundleVersion="1",
                              NSHighResolutionCapable=True))
    key = hashlib.sha256(info + icon.read_bytes())
    with engine.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            key.update(chunk)
    marker = Path("Contents/Resources/engine.sha256")
    if app.exists():
        if app.is_symlink() or not (app / marker).is_file():
            raise RuntimeError(f"Unmanaged game bundle: {app}")
        if (app / marker).read_text() == key.hexdigest() and subprocess.run(
                ["/usr/bin/codesign", "--verify", "--strict", app]).returncode == 0:
            return app / binary
    with tempfile.TemporaryDirectory(dir=runtime) as tmp:
        staged = Path(tmp) / app.name
        (staged / binary).parent.mkdir(parents=True)
        (staged / marker).parent.mkdir()
        (staged / marker).write_text(key.hexdigest())
        (staged / "Contents/Info.plist").write_bytes(info)
        shutil.copy2(icon, staged / "Contents/Resources/icon.icns")
        shutil.copy2(engine, staged / binary)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", staged], check=True)
        previous = Path(tmp) / "previous.app"
        if app.exists():
            app.rename(previous)
        try:
            staged.rename(app)
        except OSError:
            if previous.exists():
                previous.rename(app)
            raise
    return app / binary


if __name__ == "__main__":
    print(prepare(Path(sys.argv[1]), Path(sys.argv[2])))
