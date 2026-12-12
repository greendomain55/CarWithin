#!/usr/bin/env python3
"""Generate a dependency-free Xcode project for the NWG150-only build."""
import pathlib, hashlib, json, plistlib, subprocess, re

root = pathlib.Path(__file__).resolve().parents[1]
project = root / 'TDSCarKit.xcodeproj'
project.mkdir(exist_ok=True)

# Keep local signing choices when regenerating an existing project.
local_settings = {}
existing = project / 'project.pbxproj'
if existing.exists():
    converted = subprocess.run(['plutil', '-convert', 'xml1', '-o', '-', str(existing)],
                               check=True, capture_output=True)
    previous = plistlib.loads(converted.stdout)['objects']
    for item in previous.values():
        if item.get('isa') == 'PBXNativeTarget' and item.get('name') == 'TDSCarKit':
            configs = previous[item['buildConfigurationList']]['buildConfigurations']
            local_settings = {previous[key]['name']: previous[key]['buildSettings'] for key in configs}
            break

def uid(name):
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()

def q(value):
    return json.dumps(str(value))

objects = []
def add(key, value):
    objects.append(f'{uid(key)} = {{ {value} }};')
    return uid(key)

sources = sorted([*root.glob('App/*.swift'), *root.glob('App/*.m'), *root.glob('App/*.c'),
                  *(root / 'Sources/TDSCarKitCore').rglob('*.swift'),
                  *root.glob('Sources/CTDSCarKitCrypto/*.c')])
refs, builds = [], []
for path in sources:
    relative = str(path.relative_to(root))
    filetype = {'.c': 'sourcecode.c.c', '.m': 'sourcecode.c.objc', '.swift': 'sourcecode.swift'}[path.suffix]
    ref = add('ref:' + relative,
              f'isa = PBXFileReference; lastKnownFileType = {filetype}; path = {q(relative)}; sourceTree = "<group>";')
    refs.append(ref)
    builds.append(add('build:' + relative, f'isa = PBXBuildFile; fileRef = {ref};'))

assets = add('assets',
             'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = App/Assets.xcassets; sourceTree = "<group>";')
refs.append(assets)
resource_builds = [add('assets-build', f'isa = PBXBuildFile; fileRef = {assets};')]

localization_path = 'App/Localization/Localizable.xcstrings'
localization_ref = add('ref:' + localization_path,
                       f'isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = {q(localization_path)}; sourceTree = "<group>";')
refs.append(localization_ref)
resource_builds.append(add('build:' + localization_path, f'isa = PBXBuildFile; fileRef = {localization_ref};'))

privacy_children = []
for language in ['en', 'zh-Hans']:
    path = f'App/Localization/{language}.lproj/InfoPlist.strings'
    privacy_children.append(add('ref:' + path,
                                f'isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = {q(language)}; path = {q(path)}; sourceTree = "<group>";'))
privacy_group = add('privacy-localizations',
                    f'isa = PBXVariantGroup; children = ({",".join(privacy_children)},); name = InfoPlist.strings; sourceTree = "<group>";')
refs.append(privacy_group)
resource_builds.append(add('privacy-build', f'isa = PBXBuildFile; fileRef = {privacy_group};'))

# Bundle any staged MFi identity files at the app bundle root so the app can load them directly.
for path in sorted(root.glob('App/BundledIdentity/*')):
    relative = str(path.relative_to(root))
    ref = add('ref:' + relative,
              f'isa = PBXFileReference; lastKnownFileType = file; path = {q(relative)}; sourceTree = "<group>";')
    refs.append(ref)
    resource_builds.append(add('build:' + relative, f'isa = PBXBuildFile; fileRef = {ref};'))

product = add('product',
              'isa = PBXFileReference; explicitFileType = wrapper.application; path = TDSCarKit.app; sourceTree = BUILT_PRODUCTS_DIR;')
products = add('products', f'isa = PBXGroup; name = Products; children = ({product},); sourceTree = "<group>";')
add('group', f'isa = PBXGroup; children = ({",".join(refs + [products])},); sourceTree = "<group>";')
add('sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(builds)},); runOnlyForDeploymentPostprocessing = 0;')
add('resources', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(resource_builds)},); runOnlyForDeploymentPostprocessing = 0;')
add('frameworks', 'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')

common = {
    'PRODUCT_NAME': 'TDSCarKit',
    'PRODUCT_BUNDLE_IDENTIFIER': 'com.greendomain55.nwg150',
    'SWIFT_VERSION': '5.0',
    'IPHONEOS_DEPLOYMENT_TARGET': '16.0',
    'MACOSX_DEPLOYMENT_TARGET': '13.3',
    'TARGETED_DEVICE_FAMILY': '1,2',
    'SDKROOT': 'iphoneos',
    'SUPPORTED_PLATFORMS': 'iphoneos iphonesimulator macosx',
    'SUPPORTS_MACCATALYST': 'YES',
    'SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD': 'YES',
    'DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER': 'NO',
    'INFOPLIST_FILE': 'App/Info.plist',
    'GENERATE_INFOPLIST_FILE': 'NO',
    'ASSETCATALOG_COMPILER_APPICON_NAME': 'AppIcon',
    'CODE_SIGN_STYLE': 'Automatic',
    'CODE_SIGN_ENTITLEMENTS': '$(TDS_WIFI_ENTITLEMENTS)',
    'TDS_WIFI_NAME_DETECTION': 'NO',
    'TDS_WIFI_ENTITLEMENTS': 'App/TDSCarKit.entitlements',
    'SWIFT_OBJC_BRIDGING_HEADER': 'App/TDSCarKit-Bridging-Header.h',
    'HEADER_SEARCH_PATHS': '$(SRCROOT)/Sources/CTDSCarKitCrypto/include',
    'CLANG_ENABLE_MODULES': 'YES',
    'CLANG_ENABLE_OBJC_ARC': 'YES',
    'OTHER_LDFLAGS': '$(inherited) -lc++',
    'ENABLE_USER_SCRIPT_SANDBOXING': 'NO',
    'SWIFT_EMIT_LOC_STRINGS': 'NO',
    'MARKETING_VERSION': '1.0',
    'CURRENT_PROJECT_VERSION': '1',
}
common.update(local_settings.get('Release', {}).get('buildSettings', {}))

configs = []
for name, extra in [('Debug', {'SWIFT_OPTIMIZATION_LEVEL': '-Onone', 'SWIFT_ACTIVE_COMPILATION_CONDITIONS': 'DEBUG'}), ('Release', {})]:
    settings = dict(common)
    settings.update(extra)
    rendered = ' '.join(f'{k} = {q(v) if not re.fullmatch("[A-Za-z0-9_.]+", str(v)) else str(v)};' for k, v in settings.items())
    configs.append(add('config:' + name, f'isa = XCBuildConfiguration; buildSettings = {{ {rendered} }}; name = {name};'))
config_list = add('configlist', f'isa = XCConfigurationList; buildConfigurations = ({",".join(configs)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
target = add('target', f'isa = PBXNativeTarget; buildConfigurationList = {config_list}; buildPhases = ({uid("sources")}, {uid("frameworks")}, {uid("resources")}); buildRules = (); dependencies = (); name = TDSCarKit; productName = TDSCarKit; productReference = {product}; productType = "com.apple.product-type.application";')
project_obj = add('project', f'isa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1600; LastUpgradeCheck = 1600; TargetAttributes = {{ {target} = {{ CreatedOnToolsVersion = 16.0; }}; }}; }}; buildConfigurationList = {config_list}; compatibilityVersion = "Xcode 16.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, "zh-Hans",); mainGroup = {uid("group")}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target},);')
root_object = uid('project')

text = '// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 77;\n\tobjects = {\n'
text += '\n'.join('\t\t' + line for line in objects)
text += f'\n\t}};\n\trootObject = {root_object} /* Project object */;\n}}\n'
(existing if existing.exists() else project / 'project.pbxproj').write_text(text, encoding='utf-8')
print(f'Generated {project} with {len(sources)} sources')
