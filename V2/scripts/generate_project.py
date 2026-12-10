#!/usr/bin/env python3
"""Generate a small dependency-free Xcode project with stable object identifiers."""
from pathlib import Path
import hashlib
import json
root = Path(__file__).resolve().parents[1]
objects = {}
def uid(name): return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def add(identity, isa, **values):
    key = uid(identity); objects[key] = dict(isa=isa, **values); return key
class Ref(str): pass
def ref(value): return Ref(value)
def encode(value):
    if isinstance(value, Ref): return str(value)
    if isinstance(value, dict): return '{ ' + ' '.join(f'{k} = {encode(v)};' for k,v in value.items()) + ' }'
    if isinstance(value, list): return '( ' + ', '.join(encode(v) for v in value) + ' )'
    return json.dumps(str(value))
sources = sorted((root/'App').glob('*.swift'))
files = [add(str(p.relative_to(root)), 'PBXFileReference', lastKnownFileType='sourcecode.swift', path=str(p.relative_to(root)), sourceTree='<group>') for p in sources]
builds = [add('build-'+x, 'PBXBuildFile', fileRef=ref(x)) for x in files]
archive = add('bridge-library', 'PBXFileReference', lastKnownFileType='archive.ar', path='Bridge/build/ios/liblocsim_bridge.a', sourceTree='<group>')
archive_build = add('bridge-library-build', 'PBXBuildFile', fileRef=ref(archive))
product = add('app-product', 'PBXFileReference', explicitFileType='wrapper.application', path='Locsim.app', sourceTree='BUILT_PRODUCTS_DIR')
core_files = [add(str(p.relative_to(root)), 'PBXFileReference', lastKnownFileType='sourcecode.swift', path=str(p.relative_to(root)), sourceTree='<group>') for p in sorted((root/'Core/Sources/LocsimCore').glob('*.swift'))]
core_sources = [add('build-'+x, 'PBXBuildFile', fileRef=ref(x)) for x in core_files]
core = add('core-product', 'PBXFileReference', explicitFileType='archive.ar', path='libLocsimCore.a', sourceTree='BUILT_PRODUCTS_DIR')
products = add('products', 'PBXGroup', children=[ref(product), ref(core)], name='Products', sourceTree='<group>')
main = add('main', 'PBXGroup', children=[*[ref(x) for x in files + core_files], ref(archive), ref(products)], sourceTree='<group>')
core_build = add('core-build', 'PBXBuildFile', fileRef=ref(core))
core_source_phase = add('core-sources', 'PBXSourcesBuildPhase', buildActionMask=2147483647, files=[ref(x) for x in core_sources], runOnlyForDeploymentPostprocessing=0)
source_phase = add('sources', 'PBXSourcesBuildPhase', buildActionMask=2147483647, files=[ref(x) for x in builds], runOnlyForDeploymentPostprocessing=0)
framework_phase = add('frameworks', 'PBXFrameworksBuildPhase', buildActionMask=2147483647, files=[ref(archive_build), ref(core_build)], runOnlyForDeploymentPostprocessing=0)
resources = add('resources', 'PBXResourcesBuildPhase', buildActionMask=2147483647, files=[], runOnlyForDeploymentPostprocessing=0)
def configuration_list(prefix, settings):
    configs=[]
    for variant in ('Debug', 'Release'):
        merged = dict(settings)
        merged['SWIFT_OPTIMIZATION_LEVEL'] = '-Onone' if variant=='Debug' else '-O'
        configs.append(ref(add(prefix+variant, 'XCBuildConfiguration', name=variant, buildSettings=merged)))
    return add(prefix+'configs', 'XCConfigurationList', buildConfigurations=configs, defaultConfigurationIsVisible=0, defaultConfigurationName='Release')
project_config=configuration_list('project', dict(IPHONEOS_DEPLOYMENT_TARGET='17.0', SDKROOT='iphoneos', SWIFT_VERSION='5.0', CLANG_ENABLE_MODULES='YES'))
target_config=configuration_list('target', dict(PRODUCT_NAME='Locsim', PRODUCT_BUNDLE_IDENTIFIER='app.locsim.ios', INFOPLIST_FILE='Config/Info.plist', GENERATE_INFOPLIST_FILE='NO', CODE_SIGN_STYLE='Automatic', TARGETED_DEVICE_FAMILY='1', SUPPORTED_PLATFORMS='iphoneos', SWIFT_OBJC_BRIDGING_HEADER='Bridge/include/LocsimBridge.h', LIBRARY_SEARCH_PATHS=['$(inherited)', '$(PROJECT_DIR)/Bridge/build/ios'], OTHER_LDFLAGS=['$(inherited)', '-liconv', '-lresolv', '-framework', 'Security', '-framework', 'SystemConfiguration'], ENABLE_USER_SCRIPT_SANDBOXING='YES'))
core_config=configuration_list('core', dict(PRODUCT_NAME='LocsimCore', PRODUCT_MODULE_NAME='LocsimCore', DEFINES_MODULE='YES', SWIFT_INSTALL_OBJC_HEADER='NO', SKIP_INSTALL='YES', SUPPORTED_PLATFORMS='iphoneos'))
core_target=add('core-target', 'PBXNativeTarget', name='LocsimCore', productName='LocsimCore', productType='com.apple.product-type.library.static', productReference=ref(core), buildConfigurationList=ref(core_config), buildPhases=[ref(core_source_phase)], buildRules=[], dependencies=[])
proxy=add('core-proxy', 'PBXContainerItemProxy', containerPortal=ref(uid('project')), proxyType=1, remoteGlobalIDString=ref(core_target), remoteInfo='LocsimCore')
dependency=add('core-dependency', 'PBXTargetDependency', target=ref(core_target), targetProxy=ref(proxy))
target=add('target', 'PBXNativeTarget', name='Locsim', productName='Locsim', productType='com.apple.product-type.application', productReference=ref(product), buildConfigurationList=ref(target_config), buildPhases=[ref(source_phase),ref(framework_phase),ref(resources)], buildRules=[], dependencies=[ref(dependency)])
project=add('project','PBXProject', attributes={'LastUpgradeCheck':'2700'}, buildConfigurationList=ref(project_config), compatibilityVersion='Xcode 14.0', developmentRegion='en', knownRegions=['en','Base'], mainGroup=ref(main), productRefGroup=ref(products), projectDirPath='', projectRoot='', targets=[ref(target),ref(core_target)])
folder=root/'Locsim.xcodeproj';folder.mkdir(exist_ok=True)
text='// !$*UTF8*$!\n'+encode(dict(archiveVersion=1, classes={}, objectVersion=56, objects={Ref(k):v for k,v in objects.items()}, rootObject=ref(project)))+'\n'
(folder/'project.pbxproj').write_text(text)
schemes=folder/'xcshareddata/xcschemes';schemes.mkdir(parents=True,exist_ok=True)
(schemes/'Locsim.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Locsim.app" BlueprintName="Locsim" ReferencedContainer="container:Locsim.xcodeproj"/></BuildActionEntry></BuildActionEntries></BuildAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="NO"><BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="Locsim.app" BlueprintName="Locsim" ReferencedContainer="container:Locsim.xcodeproj"/></BuildableProductRunnable></LaunchAction>
<ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
print(folder)
