#!/usr/bin/env python3
"""Convert this Mac's pymobiledevice3 RPPairing record for local iPhone import.

This command never initiates pairing and never uploads or prints credentials.
"""
import argparse
import os
from pathlib import Path
import plistlib
import tempfile

def convert(record, fallback_identifier=None):
    private = record.get('private_key')
    public = record.get('public_key')
    if not isinstance(private, bytes) or len(private) != 32 or not isinstance(public, bytes) or len(public) != 32:
        raise ValueError('This is not a valid RPPairing record; a USB lockdown pairing file cannot be used.')
    identifier = record.get('identifier') or record.get('host_identifier') or fallback_identifier
    if not isinstance(identifier, str) or not identifier:
        raise ValueError('Host identifier is missing. Run with the same Mac/Python environment used to pair, or provide --host-id.')
    result = dict(private_key=private, public_key=public, identifier=identifier)
    alt_irk = record.get('alt_irk') or record.get('peer_alt_irk')
    if isinstance(alt_irk, bytes) and len(alt_irk) == 16:
        result['alt_irk'] = alt_irk
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('record', type=Path, help='The remote_*.plist record produced by pymobiledevice3 on this Mac')
    parser.add_argument('output', type=Path, help='New output file; existing files are never overwritten')
    parser.add_argument('--host-id', help='Only needed if pairing used a different host identifier')
    args = parser.parse_args()
    if args.record.stat().st_size > 1024*1024:
        parser.error('Pairing file is unexpectedly large')
    fallback = args.host_id
    if not fallback:
        try:
            from pymobiledevice3.pair_records import generate_host_id
            fallback = generate_host_id()
        except ImportError:
            pass
    try:
        record = plistlib.loads(args.record.read_bytes())
        result = convert(record, fallback)
        # O_EXCL prevents accidental replacement; 0600 protects the private key.
        fd = os.open(args.output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        try:
            with os.fdopen(fd, 'wb') as output:
                plistlib.dump(result, output)
        except BaseException:
            args.output.unlink(missing_ok=True)
            raise
    except (ValueError, OSError, plistlib.InvalidFileException) as error:
        parser.error(str(error))
    print('Pairing export created. Transfer directly to your iPhone, import into Locsim, then remove the transfer copy.')

if __name__ == '__main__': main()
