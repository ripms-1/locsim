"""Open the native Apple MapKit V1 window against the existing local backend."""
from pathlib import Path
import subprocess

HERE = Path(__file__).resolve().parent
BUNDLE = HERE / 'native/build/Locsim V1.app'

def open_window():
    binary = BUNDLE / 'Contents/MacOS/LocsimV1'
    source = HERE / 'native/LocsimMac.swift'
    subprocess.run(['python3', str(HERE / 'native/make_controls.py')], check=True)
    if not binary.exists() or source.stat().st_mtime > binary.stat().st_mtime:
        subprocess.run([str(HERE / 'native/build.sh')], check=True)
    subprocess.run(['open', '-W', '-a', str(BUNDLE)], check=True)

if __name__ == '__main__':
    open_window()
