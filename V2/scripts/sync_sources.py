#!/usr/bin/env python3
"""Add app/core Swift sources while preserving existing Xcode signing settings."""
from pathlib import Path
import hashlib, json, plistlib, subprocess
root = Path(__file__).resolve().parents[1]
project = root/'Locsim.xcodeproj/project.pbxproj'
data = json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',str(project)]))
objects = data['objects']
main = objects[objects[data['rootObject']]['mainGroup']]
uid = lambda value: hashlib.sha1(value.encode()).hexdigest()[:24].upper()
for folder, target_name in [('App','Locsim'), ('Core/Sources/LocsimCore','LocsimCore')]:
    target = next(o for o in objects.values() if o.get('isa') == 'PBXNativeTarget' and o.get('name') == target_name)
    phase = next(objects[p] for p in target['buildPhases'] if objects[p]['isa'] == 'PBXSourcesBuildPhase')
    for path in sorted((root/folder).glob('*.swift')):
        relative = str(path.relative_to(root)); file_id = uid(relative); build_id = uid('build-'+file_id)
        objects[file_id] = dict(isa='PBXFileReference', lastKnownFileType='sourcecode.swift', path=relative, sourceTree='<group>')
        objects[build_id] = dict(isa='PBXBuildFile', fileRef=file_id)
        if file_id not in main['children']: main['children'].insert(0,file_id)
        if build_id not in phase['files']: phase['files'].append(build_id)
project.write_bytes(plistlib.dumps(data, sort_keys=False))
print('Sources synchronized; signing settings preserved.')
