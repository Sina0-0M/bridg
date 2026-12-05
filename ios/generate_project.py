"""Regenerates DualPhoneCompanion.xcodeproj from the Swift files in DualPhoneCompanion/."""
import hashlib, pathlib

root = pathlib.Path(__file__).parent
sources = sorted(p.name for p in (root / "DualPhoneCompanion").glob("*.swift"))
def uid(key): return hashlib.sha1(key.encode()).hexdigest()[:24].upper()

objects = []
def add(key, body): objects.append(f"\t\t{uid(key)} = {{{body}}};"); return uid(key)
def lst(ids): return "(" + "".join(i + ", " for i in ids) + ")"

refs, builds = [], []
for name in sources:
    r = add("ref" + name, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {name}; sourceTree = "<group>";')
    refs.append(r)
    builds.append(add("build" + name, f"isa = PBXBuildFile; fileRef = {r};"))
assets = add("assets", 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>";')
plist = add("plist", 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>";')
assets_build = add("assetsbuild", f"isa = PBXBuildFile; fileRef = {assets};")
product = add("product", 'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = DualPhoneCompanion.app; sourceTree = BUILT_PRODUCTS_DIR;')
group = add("group", f'isa = PBXGroup; children = {lst(refs + [assets, plist])}; path = DualPhoneCompanion; sourceTree = "<group>";')
products = add("products", f'isa = PBXGroup; children = {lst([product])}; name = Products; sourceTree = "<group>";')
main = add("main", f'isa = PBXGroup; children = {lst([group, products])}; sourceTree = "<group>";')
src_phase = add("srcphase", f"isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = {lst(builds)}; runOnlyForDeploymentPostprocessing = 0;")
res_phase = add("resphase", f"isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = {lst([assets_build])}; runOnlyForDeploymentPostprocessing = 0;")

def configs(prefix, settings):
    out = []
    for name in ("Debug", "Release"):
        extra = dict(settings)
        if prefix == "project":
            extra["SWIFT_OPTIMIZATION_LEVEL"] = '"-Onone"' if name == "Debug" else '"-O"'
        body = " ".join(f"{k} = {v};" for k, v in extra.items())
        out.append(add(prefix + name, f"isa = XCBuildConfiguration; buildSettings = {{{body}}}; name = {name};"))
    return add(prefix + "list", f"isa = XCConfigurationList; buildConfigurations = {lst(out)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")

project_configs = configs("project", {"SDKROOT": "iphoneos", "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SWIFT_VERSION": "5.0", "CLANG_ENABLE_MODULES": "YES"})
target_configs = configs("target", {
    "PRODUCT_BUNDLE_IDENTIFIER": "ir.dpb.companion", "PRODUCT_NAME": '"$(TARGET_NAME)"',
    "INFOPLIST_FILE": "DualPhoneCompanion/Info.plist", "GENERATE_INFOPLIST_FILE": "NO",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "CODE_SIGN_STYLE": "Automatic", "TARGETED_DEVICE_FAMILY": "1",
    "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"'})
target = add("target", f'isa = PBXNativeTarget; buildConfigurationList = {target_configs}; buildPhases = {lst([src_phase, res_phase])}; buildRules = (); dependencies = (); name = DualPhoneCompanion; productName = DualPhoneCompanion; productReference = {product}; productType = "com.apple.product-type.application";')
project = add("projectobj", f'isa = PBXProject; buildConfigurationList = {project_configs}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, fa, ); mainGroup = {main}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = {lst([target])};')

out = root / "DualPhoneCompanion.xcodeproj"
out.mkdir(exist_ok=True)
(out / "project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n"
    + "\n".join(objects) + f"\n\t}};\n\trootObject = {project};\n}}\n")
