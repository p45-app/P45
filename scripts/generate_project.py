#!/usr/bin/env python3
"""Generate a small, dependency-free Xcode project. Run again after adding sources."""
from pathlib import Path
import hashlib
import json

root = Path(__file__).resolve().parents[1]
objects = {}
def uid(name): return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
def quote(s): return json.dumps(s)
def obj(key, text):
    objects[uid(key)] = text
    return uid(key)
def configs(target, extra):
    ids = []
    for mode in ('Debug', 'Release'):
        base = {'SWIFT_VERSION':'5.0', 'IPHONEOS_DEPLOYMENT_TARGET':'17.0',
                'SDKROOT':'iphoneos', 'CLANG_ENABLE_MODULES':'YES',
                'SWIFT_OPTIMIZATION_LEVEL': '-Onone' if mode == 'Debug' else '-O'}
        base.update(extra)
        values = ' '.join(f'{k} = {quote(v)};' for k,v in base.items())
        ids.append(obj(target+mode, f'{{isa = XCBuildConfiguration; buildSettings = {{{values}}}; name = {mode};}}'))
    return obj(target+'configs', '{isa = XCConfigurationList; buildConfigurations = ('+','.join(ids)+',); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;}')

app_product = obj('app-product', '{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = OpenBlue.app; sourceTree = BUILT_PRODUCTS_DIR;}')
test_product = obj('test-product', '{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = OpenBlueTests.xctest; sourceTree = BUILT_PRODUCTS_DIR;}')
widget_product = obj('widget-product', '{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = P45Widgets.appex; sourceTree = BUILT_PRODUCTS_DIR;}')
app_files, app_resource_files, test_files, test_resources, references = [], [], [], [], []
widget_files, widget_resource_files = [], []
for folder in ['OpenBlue','OpenBlueTests','P45Shared','P45Widgets']:
    for path in sorted((root/folder).rglob('*')):
        if not (path.is_file() and path.suffix in ['.swift','.json','.usdz','.svg','.plist','.entitlements'] or path.is_dir() and path.suffix == '.xcassets'): continue
        if any(parent.suffix == '.xcassets' for parent in path.parents): continue
        relative = path.relative_to(root).as_posix()
        kind = {'.swift':'sourcecode.swift','.json':'text.json','.usdz':'file.usdz','.svg':'image.svg','.xcassets':'folder.assetcatalog','.plist':'text.plist.xml','.entitlements':'text.plist.entitlements'}[path.suffix]
        ref = obj('ref'+relative, f'{{isa = PBXFileReference; lastKnownFileType = {kind}; path = {quote(relative)}; sourceTree = SOURCE_ROOT;}}')
        references.append(ref)
        if path.suffix in ['.plist','.entitlements']: continue
        build = obj('build'+relative, f'{{isa = PBXBuildFile; fileRef = {ref};}}')
        if folder == 'OpenBlue':
            (app_files if path.suffix == '.swift' else app_resource_files).append(build)
        elif folder == 'OpenBlueTests':
            (test_files if path.suffix == '.swift' else test_resources).append(build)
        elif folder == 'P45Widgets':
            (widget_files if path.suffix == '.swift' else widget_resource_files).append(build)
        else:
            (app_files if path.suffix == '.swift' else app_resource_files).append(build)
            widget_build = obj('widget-build'+relative, f'{{isa = PBXBuildFile; fileRef = {ref};}}')
            (widget_files if path.suffix == '.swift' else widget_resource_files).append(widget_build)

def phase(key, kind, files):
    entries = ','.join(files) + (',' if files else '')
    return obj(key, f'{{isa = {kind}; buildActionMask = 2147483647; files = ('+entries+'); runOnlyForDeploymentPostprocessing = 0;}')
app_sources = phase('app-sources','PBXSourcesBuildPhase',app_files)
app_resources = phase('app-resources','PBXResourcesBuildPhase',app_resource_files)
app_frameworks = phase('app-frameworks','PBXFrameworksBuildPhase',[])
test_sources = phase('test-sources','PBXSourcesBuildPhase',test_files)
test_resource_phase = phase('test-resources','PBXResourcesBuildPhase',test_resources)
test_frameworks = phase('test-frameworks','PBXFrameworksBuildPhase',[])
widget_sources = phase('widget-sources','PBXSourcesBuildPhase',widget_files)
widget_resources = phase('widget-resources','PBXResourcesBuildPhase',widget_resource_files)
widget_frameworks = phase('widget-frameworks','PBXFrameworksBuildPhase',[])
embed_widget = obj('embed-widget-file', f'{{isa = PBXBuildFile; fileRef = {widget_product}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy,);}};}}')
embed_phase = obj('embed-widgets', f'{{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = ({embed_widget},); name = "Embed App Extensions"; runOnlyForDeploymentPostprocessing = 0;}}')
app_config = configs('app', {
    'APP_SHORTCUTS_ENABLE_FLEXIBLE_MATCHING':'NO',
    'PRODUCT_BUNDLE_IDENTIFIER':'$(P45_APP_BUNDLE_ID)', 'PRODUCT_NAME':'$(TARGET_NAME)',
    'CODE_SIGN_STYLE':'Automatic','GENERATE_INFOPLIST_FILE':'YES','TARGETED_DEVICE_FAMILY':'1',
    'INFOPLIST_KEY_CFBundleDisplayName':'P45',
    'INFOPLIST_FILE':'OpenBlue/Info.plist',
    'CODE_SIGN_ENTITLEMENTS':'OpenBlue/P45.entitlements',
    'ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon',
    'INFOPLIST_KEY_NSFaceIDUsageDescription':'Bekreft identiteten din før bilen låses opp.',
    'INFOPLIST_KEY_UILaunchScreen_Generation':'YES',
    'INFOPLIST_KEY_UIApplicationSceneManifest_Generation':'YES',
    'INFOPLIST_KEY_UISupportedInterfaceOrientations':'UIInterfaceOrientationPortrait',
    'MARKETING_VERSION':'0.13.2','CURRENT_PROJECT_VERSION':'27',
    'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/Frameworks',
    'ENABLE_TESTABILITY':'YES'})
test_config = configs('test', {
    'PRODUCT_BUNDLE_IDENTIFIER':'$(P45_APP_BUNDLE_ID).tests','PRODUCT_NAME':'$(TARGET_NAME)',
    'GENERATE_INFOPLIST_FILE':'YES','TARGETED_DEVICE_FAMILY':'1',
    'TEST_HOST':'$(BUILT_PRODUCTS_DIR)/OpenBlue.app/OpenBlue',
    'BUNDLE_LOADER':'$(TEST_HOST)','LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/Frameworks @loader_path/Frameworks'})
widget_config = configs('widget', {
    'APP_SHORTCUTS_ENABLE_FLEXIBLE_MATCHING':'NO',
    'PRODUCT_BUNDLE_IDENTIFIER':'$(P45_APP_BUNDLE_ID).widgets','PRODUCT_NAME':'$(TARGET_NAME)',
    'CODE_SIGN_STYLE':'Automatic','GENERATE_INFOPLIST_FILE':'YES','TARGETED_DEVICE_FAMILY':'1',
    'INFOPLIST_FILE':'P45Widgets/Info.plist','INFOPLIST_KEY_CFBundleDisplayName':'P45',
    'CODE_SIGN_ENTITLEMENTS':'P45Widgets/P45Widgets.entitlements',
    'SKIP_INSTALL':'YES','APPLICATION_EXTENSION_API_ONLY':'YES',
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS':'$(inherited) P45_WIDGET_EXTENSION',
    'MARKETING_VERSION':'0.13.2','CURRENT_PROJECT_VERSION':'27',
    'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks'})
project_config = configs('project', {'P45_APP_BUNDLE_ID':'no.openblue.p45','P45_WIDGET_GROUP':'group.$(P45_APP_BUNDLE_ID)'})
widget_target = obj('widget-target', f'{{isa = PBXNativeTarget; buildConfigurationList = {widget_config}; buildPhases = ({widget_sources},{widget_frameworks},{widget_resources},); buildRules = (); dependencies = (); name = P45Widgets; productName = P45Widgets; productReference = {widget_product}; productType = "com.apple.product-type.app-extension";}}')
widget_proxy = obj('widget-proxy', f'{{isa = PBXContainerItemProxy; containerPortal = {uid("project")}; proxyType = 1; remoteGlobalIDString = {widget_target}; remoteInfo = P45Widgets;}}')
widget_dependency = obj('widget-dependency', f'{{isa = PBXTargetDependency; target = {widget_target}; targetProxy = {widget_proxy};}}')
app_target = obj('app-target', f'{{isa = PBXNativeTarget; buildConfigurationList = {app_config}; buildPhases = ({app_sources},{app_frameworks},{app_resources},{embed_phase},); buildRules = (); dependencies = ({widget_dependency},); name = OpenBlue; productName = OpenBlue; productReference = {app_product}; productType = "com.apple.product-type.application";}}')
proxy = obj('test-proxy', f'{{isa = PBXContainerItemProxy; containerPortal = {uid("project")}; proxyType = 1; remoteGlobalIDString = {app_target}; remoteInfo = OpenBlue;}}')
dependency = obj('test-dependency', f'{{isa = PBXTargetDependency; target = {app_target}; targetProxy = {proxy};}}')
test_target = obj('test-target', f'{{isa = PBXNativeTarget; buildConfigurationList = {test_config}; buildPhases = ({test_sources},{test_frameworks},{test_resource_phase},); buildRules = (); dependencies = ({dependency},); name = OpenBlueTests; productName = OpenBlueTests; productReference = {test_product}; productType = "com.apple.product-type.bundle.unit-test";}}')
products = obj('products', f'{{isa = PBXGroup; children = ({app_product},{widget_product},{test_product},); name = Products; sourceTree = "<group>";}}')
main_group = obj('main-group', '{isa = PBXGroup; children = ('+','.join(references+[products])+',); sourceTree = "<group>";}')
app_groups = 'SystemCapabilities = {com.apple.ApplicationGroups.iOS = {enabled = 1;};};'
project = obj('project', f'{{isa = PBXProject; attributes = {{LastUpgradeCheck = 1600; BuildIndependentTargetsInParallel = YES; TargetAttributes = {{{app_target} = {{{app_groups}}}; {widget_target} = {{{app_groups}}}; {test_target} = {{TestTargetID = {app_target};}};}};}}; buildConfigurationList = {project_config}; compatibilityVersion = "Xcode 14.0"; developmentRegion = nb; hasScannedForEncodings = 0; knownRegions = (nb,en,Base,); mainGroup = {main_group}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({app_target},{widget_target},{test_target},);}}')
bundle = root/'OpenBlue.xcodeproj'
bundle.mkdir(exist_ok=True)
(bundle/'project.pbxproj').write_text('// !$*UTF8*$!\n{archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+'\n'.join(f'{k} = {v};' for k,v in objects.items())+'\n}; rootObject = '+project+';}\n')
schemes = bundle/'xcshareddata'/'xcschemes'
schemes.mkdir(parents=True,exist_ok=True)
def buildable(identifier,name):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{identifier}" BuildableName="{name}" BlueprintName="{name.split(".")[0]}" ReferencedContainer="container:OpenBlue.xcodeproj"/>'
app_ref = buildable(app_target,'OpenBlue.app')
test_ref = buildable(test_target,'OpenBlueTests.xctest')
(schemes/'OpenBlue.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{app_ref}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{test_ref}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app_ref}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
print(f'Generated {bundle}')
