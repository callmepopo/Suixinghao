#!/usr/bin/env python3
"""Run the shipped VoIPCalls against deterministic CallKit/PushKit doubles."""
import os
import subprocess
from pathlib import Path
root = Path(__file__).resolve().parents[1]
out = root / '.build/checks/incoming-call'
out.mkdir(parents=True, exist_ok=True)
source = (root / 'Suixinghao/VoIPCalls.swift').read_text()
for module in ['AVFoundation', 'CallKit', 'PushKit', 'UIKit']:
    source = source.replace(f'import {module}\n', '')
(out / 'VoIPCalls.swift').write_text(source)
env = os.environ.copy()
env.setdefault('DEVELOPER_DIR', '/Applications/Xcode.app/Contents/Developer')
subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-module-cache-path', str(out / 'module-cache'), str(out / 'VoIPCalls.swift'),
                *(str(root / 'Suixinghao' / name) for name in ['CallSession.swift', 'API.swift', 'ConnectionHistory.swift']),
                str(root / 'scripts/fixtures/incoming-call.swift'), '-o', str(out / 'check')], env=env, check=True)
subprocess.run([str(out / 'check')], check=True, timeout=60)
