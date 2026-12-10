"""Restore the saved location preferences without restarting protected services."""
import fcntl
import os
import stat
import sys
import mac_location_lab as lab


def boot_id():
    return lab.run(['/usr/sbin/sysctl', '-n', 'kern.boottime']).stdout.strip()


def read_marker(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd) as source:
        info = os.fstat(source.fileno())
        if info.st_uid != 0 or stat.S_IMODE(info.st_mode) != 0o600 or info.st_size > 1024:
            raise RuntimeError('Recovery marker permissions invalid; backup retained.')
        return source.read()


def recover(verify_after_restart=False):
    backup = lab.STATE / 'original.json'
    marker = lab.STATE / 'recovery-boot.txt'
    if not backup.exists():
        print('No original backup is present. No settings changed.', flush=True)
        return
    before = lab.read_backup()
    if verify_after_restart:
        if not marker.exists() or read_marker(marker) == boot_id():
            raise RuntimeError('Restart the Mac normally before running post-restart verification. Backup retained.')
        if lab.snapshot() != before:
            raise RuntimeError('Post-restart settings differ from the backup. Backup retained; report this result.')
        backup.unlink()
        marker.unlink()
        print('RESTORE VERIFIED AFTER RESTART: all six original preferences match. Recovery backup cleared.', flush=True)
        print('Check the MacBook pin in Find My on your iPhone; cloud updates may lag.', flush=True)
        return
    lab.restore(before)
    if lab.snapshot() != before:
        raise RuntimeError('Restored settings do not match the original backup. Backup retained.')
    if not marker.exists():
        fd = os.open(marker, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, 'w') as output:
            output.write(boot_id())
            output.flush()
            os.fsync(output.fileno())
    lab.run(['/usr/bin/notifyutil', '-p', 'com.apple.locationd/Prefs'], check=False)
    print('ORIGINAL SETTINGS VERIFIED: all six saved preferences match.', flush=True)
    print('No protected service restart was attempted. Backup retained.', flush=True)
    print('Save your work, restart the Mac normally, then tell Codex you are back.', flush=True)


def main():
    if os.geteuid() != 0:
        raise RuntimeError('Administrator access is required.')
    lab.private_directory()
    fd = os.open(lab.STATE / 'lock', os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        recover('--verify-after-restart' in sys.argv)


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print('Recovery did not complete. Original backup retained.', flush=True)
        print(str(error), flush=True)
        sys.exit(1)
