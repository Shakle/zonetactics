#!/usr/bin/env python3
"""Give the running engine the native launcher's bundle name and icon."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile


APP_NAME = 'Global War Mac Debug.app'


def digest(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(block)
    return value.hexdigest()


def verify(app):
    return subprocess.run(['/usr/bin/codesign', '--verify', '--strict', '--deep', str(app)],
                          capture_output=True, text=True)


def prepare(game, runtime):
    engine = runtime / 'bin/xr_3da'
    template = next((p for p in [game / APP_NAME, Path('/Applications') / APP_NAME]
                     if (p / 'Contents/MacOS/launcher').is_file()
                     and (p / 'Contents/MacOS/launcher').open('rb').read(4) == b'\xcf\xfa\xed\xfe'), None)
    if template is None:
        raise RuntimeError('The signed native Global War Mac Debug.app is missing')
    info_raw = (template / 'Contents/Info.plist').read_bytes()
    info = plistlib.loads(info_raw)
    assert info['CFBundleExecutable'] == 'launcher'
    assert info['CFBundleName'] == 'Global War Mac Debug'
    signature = verify(template)
    if signature.returncode:
        raise RuntimeError(signature.stderr)
    engine_hash = digest(engine)
    inputs = {
        'version': 1,
        'engine_sha256': engine_hash,
        'launcher_sha256': digest(template / 'Contents/MacOS/launcher'),
        'icon_sha256': digest(template / 'Contents/Resources/icon.icns'),
        'info_sha256': hashlib.sha256(info_raw).hexdigest(),
        'game_root': str(game),
    }
    app = runtime / APP_NAME
    helper = app / 'Contents/MacOS/xr_3da'
    marker = runtime / '.native-game-app.json'
    if marker.is_file() and helper.is_file() and os.path.samefile(helper, engine):
        if json.loads(marker.read_text()) == inputs and verify(app).returncode == 0:
            return helper

    # Keep the engine as a hard link to the current runtime binary. No frozen
    # engine copy is installed: an atomic engine update triggers a new bundle.
    with tempfile.TemporaryDirectory(prefix='.native-game-app-', dir=runtime) as temporary:
        work = Path(temporary)
        staged = work / APP_NAME
        (staged / 'Contents/MacOS').mkdir(parents=True)
        (staged / 'Contents/Resources').mkdir()
        (staged / 'Contents/Info.plist').write_bytes(info_raw)
        shutil.copy2(template / 'Contents/MacOS/launcher', staged / 'Contents/MacOS/launcher')
        shutil.copy2(template / 'Contents/Resources/icon.icns', staged / 'Contents/Resources/icon.icns')
        (staged / 'Contents/Resources/game-root.txt').write_text(str(game) + '\n')
        os.link(engine, staged / 'Contents/MacOS/xr_3da')
        signing = subprocess.run(['/usr/bin/codesign', '--force', '--sign', '-', '--timestamp=none',
                                  '--identifier', info['CFBundleIdentifier'], str(staged)],
                                 capture_output=True, text=True)
        if signing.returncode:
            raise RuntimeError(signing.stderr)
        assert digest(engine) == engine_hash, 'Signing changed the runtime engine'
        signature = verify(staged)
        if signature.returncode:
            raise RuntimeError(signature.stderr)
        previous = work / 'previous.app'
        if app.exists():
            assert app.is_dir() and not app.is_symlink(), 'Unexpected runtime bundle'
            os.rename(app, previous)
        try:
            os.rename(staged, app)
        except Exception:
            if previous.exists():
                os.rename(previous, app)
            raise
        pending = marker.with_suffix('.tmp')
        pending.write_text(json.dumps(inputs, indent=2) + '\n')
        os.replace(pending, marker)
    assert os.path.samefile(helper, engine)
    return helper


if __name__ == '__main__':
    print(prepare(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()))
