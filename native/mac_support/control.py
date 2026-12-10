"""Locsim's administrator-only, reboot-based Mac location controller.
Preference access adapted from TimBitBox/mac-location-spoofer (MIT).
"""
import argparse
import fcntl
import json
import os
import sys
import mac_location_lab as lab
import recover


def prepare(latitude, longitude):
    values = lab.validate_location(latitude, longitude, 10)
    if (lab.STATE / 'recovery-boot.txt').exists():
        raise RuntimeError('Finish restoring and verifying after a restart before teleporting again.')
    before = lab.snapshot()
    backup = lab.STATE / 'original.json'
    if backup.exists():
        lab.read_backup()
    else:
        lab.save_backup(before)
    try:
        for domain in lab.DOMAINS:
            for key, value in zip(lab.KEYS, values):
                lab.preference(domain, 'write', key, value)
        after = lab.snapshot()
        for domain in lab.DOMAINS:
            for key, value in zip(lab.KEYS, values):
                actual = after[domain][key]
                if actual is None or abs(actual-value) > (0.00002 if key != 'SimulatedLocationAccuracy' else 0.01):
                    raise RuntimeError('Location readback did not match. Original backup retained.')
    except BaseException:
        lab.restore(before)
        if lab.snapshot() != before:
            raise RuntimeError('Rollback verification failed. Use Restore real location; backup retained.')
        raise
    return 'Location saved and checked. Restart your Mac to apply it, then check Maps and Find My. No automatic restore timer is running.'


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['teleport', 'restore', 'verify'])
    parser.add_argument('--latitude', type=float)
    parser.add_argument('--longitude', type=float)
    args = parser.parse_args()
    if os.geteuid() != 0:
        raise RuntimeError('Administrator approval is required.')
    lab.private_directory()
    fd = os.open(lab.STATE / 'lock', os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.action == 'teleport':
            if args.latitude is None or args.longitude is None:
                raise ValueError('Choose a location first.')
            message = prepare(args.latitude, args.longitude)
        else:
            if not (lab.STATE / 'original.json').exists():
                message = 'No saved Mac simulation session. No settings changed.'
            else:
                recover.recover(args.action == 'verify')
                message = ('Restore verified after restart. Original settings match and recovery backup cleared. Check Maps and Find My.' if args.action == 'verify' else 'Original settings restored and checked. Restart your Mac to finish restoring, then click Verify restore after restart.')
        print(json.dumps({'ok': True, 'action': args.action, 'message': message, 'needsRecovery': (lab.STATE / 'original.json').exists()}), flush=True)


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print(json.dumps({'ok': False, 'message': str(error), 'needsRecovery': (lab.STATE / 'original.json').exists()}), flush=True)
        sys.exit(1)
