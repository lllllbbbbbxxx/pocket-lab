#!/usr/bin/env python3
"""Read-only verification: never rewrites the frozen expectations."""
from pathlib import Path
import hashlib
import sys

project = Path(__file__).resolve().parents[1]
checks = [(project, project / 'specs/FROZEN.sha256'),
          (project, project / 'specs/DEVICE-ARCHITECTURE-FROZEN.sha256'),
          (project, project / 'specs/DEVICE-CANCELLATION-FROZEN.sha256'),
          (project, project / 'specs/CREATIONS-V02-FROZEN.sha256'),
          (project, project / 'specs/CREATIONS-V02-REENTRANCY-FROZEN.sha256'),
          (project, project / 'specs/CREATIONS-V02-OBSERVATION-FROZEN.sha256'),
          (project.parent, project / 'docs/evidence/baseline.sha256')]
failed = False
for base, manifest in checks:
    count = 0
    for line in manifest.read_text().splitlines():
        expected, relative = line.split('  ', 1)
        path = base / relative
        actual = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else 'MISSING'
        if actual != expected:
            print(f'FAIL {relative}: expected {expected}, got {actual}')
            failed = True
        count += 1
    print(f'{manifest.name}: {count} files checked')
print('PASS: frozen contract and original project unchanged' if not failed else 'FAIL: fingerprint mismatch')
sys.exit(1 if failed else 0)
