#!/usr/bin/env python3
"""Deterministic, dependency-free Xcode project generation for the native app."""
import hashlib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
project = root / "MacNTFS.xcodeproj"
project.mkdir(exist_ok=True)

def uid(value):
    return hashlib.sha256(value.encode()).hexdigest()[:24].upper()

files = sorted(p for folder in ["Core", "App", "IPC"] for p in (root / "Sources" / folder).rglob("*.swift"))
helper_files = sorted(p for folder in ["Core", "Helper", "IPC"] for p in (root / "Sources" / folder).rglob("*.swift"))
objects = []
def obj(key, content):
    objects.append(f"\t\t{uid(key)} = {{ {content} }};")

for path in sorted(set(files + helper_files)):
    rel = path.relative_to(root).as_posix()
    obj(rel, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{rel}"; sourceTree = "<group>";')
    obj("build:" + rel, f"isa = PBXBuildFile; fileRef = {uid(rel)};")
    if path in helper_files:
        obj("helper-build:" + rel, f"isa = PBXBuildFile; fileRef = {uid(rel)};")

obj("product", 'isa = PBXFileReference; explicitFileType = wrapper.application; path = MacNTFS.app; sourceTree = BUILT_PRODUCTS_DIR;')
obj("plist", 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Resources/Info.plist; sourceTree = "<group>";')
refs = ", ".join(uid(p.relative_to(root).as_posix()) for p in sorted(set(files + helper_files)))
obj("macntfs-icon", 'isa = PBXFileReference; lastKnownFileType = image.icns; path = Resources/MacNTFS.icns; sourceTree = "<group>";')
obj("icon-build", f'isa = PBXBuildFile; fileRef = {uid("macntfs-icon")};')
obj("components", 'isa = PBXFileReference; lastKnownFileType = folder; path = Resources/Components; sourceTree = "<group>";')
obj("components-build", f'isa = PBXBuildFile; fileRef = {uid("components")};')
obj("main-group", f'isa = PBXGroup; children = ({refs}, {uid("plist")}, {uid("macntfs-icon")}, {uid("engine-folder")}, {uid("components")}, {uid("daemon-plist")}, {uid("products")}); sourceTree = "<group>";')
obj("products", f'isa = PBXGroup; name = Products; children = ({uid("product")}, {uid("helper-product")}); sourceTree = "<group>";')
obj("helper-product", 'isa = PBXFileReference; explicitFileType = "compiled.mach-o.executable"; path = org.macntfs.MountHelper; sourceTree = BUILT_PRODUCTS_DIR;')
helper_refs = ", ".join(uid("helper-build:" + p.relative_to(root).as_posix()) for p in helper_files)
obj("helper-sources", f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({helper_refs}); runOnlyForDeploymentPostprocessing = 0;')
obj("helper-copy-file", f'isa = PBXBuildFile; fileRef = {uid("helper-product")}; settings = {{ ATTRIBUTES = (CodeSignOnCopy); }};')
obj("helper-copy", f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = Contents/Library/HelperTools; dstSubfolderSpec = 1; files = ({uid("helper-copy-file")}); runOnlyForDeploymentPostprocessing = 0;')
obj("daemon-plist", 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Resources/org.macntfs.MountHelper.plist; sourceTree = "<group>";')
obj("daemon-copy-file", f'isa = PBXBuildFile; fileRef = {uid("daemon-plist")};')
obj("daemon-copy", f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = Contents/Library/LaunchDaemons; dstSubfolderSpec = 1; files = ({uid("daemon-copy-file")}); runOnlyForDeploymentPostprocessing = 0;')
obj("helper-dependency", f'isa = PBXTargetDependency; target = {uid("helper-target")};')
build_refs = ", ".join(uid("build:" + p.relative_to(root).as_posix()) for p in files)
obj("sources", f"isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({build_refs}); runOnlyForDeploymentPostprocessing = 0;")
obj("frameworks", "isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")
obj("engine-folder", 'isa = PBXFileReference; lastKnownFileType = folder; path = Resources/Engine; sourceTree = "<group>";')
obj("engine-build", f'isa = PBXBuildFile; fileRef = {uid("engine-folder")};')
obj("resources", f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({uid("engine-build")}, {uid("icon-build")}, {uid("components-build")}); runOnlyForDeploymentPostprocessing = 0;')

for config in ["Debug", "Release"]:
    settings = {
        "SDKROOT": "macosx", "MACOSX_DEPLOYMENT_TARGET": "13.0", "SWIFT_VERSION": "5.0",
        "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
        "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"' if config == "Debug" else '"-O"',
        "DEBUG_INFORMATION_FORMAT": '"dwarf"' if config == "Debug" else '"dwarf-with-dsym"',
        "ONLY_ACTIVE_ARCH": "NO", "ARCHS": '"arm64 x86_64"',
        "SWIFT_COMPILATION_MODE": "incremental" if config == "Debug" else "wholemodule",
    }
    if config == "Debug":
        settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
    obj("project-" + config, "isa = XCBuildConfiguration; name = " + config + "; buildSettings = {" +
        " ".join(f"{k} = {v};" for k, v in settings.items()) + "};")
    settings = {
        "PRODUCT_NAME": "MacNTFS", "PRODUCT_BUNDLE_IDENTIFIER": "org.macntfs.MacNTFS",
        "INFOPLIST_FILE": "Resources/Info.plist", "GENERATE_INFOPLIST_FILE": "NO",
        "CODE_SIGN_STYLE": "Manual", "CODE_SIGN_IDENTITY": '"-"',
        "ENABLE_HARDENED_RUNTIME": "YES", "ENABLE_APP_SANDBOX": "NO",
        "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/../Frameworks"',
        "COMBINE_HIDPI_IMAGES": "YES",
        # The helper and both engine executables are signed before the copy phase.
        "COPY_PHASE_STRIP": "NO",
        # This menu bar app defines no App Intents. Revisit if adding AppIntents.
        "LM_SKIP_METADATA_EXTRACTION": "YES",
    }
    obj("target-" + config, "isa = XCBuildConfiguration; name = " + config + "; buildSettings = {" +
        " ".join(f"{k} = {v};" for k, v in settings.items()) + "};")
    settings = {"PRODUCT_NAME": "org.macntfs.MountHelper", "PRODUCT_BUNDLE_IDENTIFIER": "org.macntfs.MountHelper",
                "CODE_SIGN_STYLE": "Manual", "CODE_SIGN_IDENTITY": '"-"', "ENABLE_HARDENED_RUNTIME": "YES",
                "SWIFT_MODULE_NAME": "MacNTFSMountHelper", "SKIP_INSTALL": "YES"}
    obj("helper-" + config, "isa = XCBuildConfiguration; name = " + config + "; buildSettings = {" +
        " ".join(f"{k} = {v};" for k, v in settings.items()) + "};")

for owner in ["project", "target", "helper"]:
    obj(owner + "-configs", f'isa = XCConfigurationList; buildConfigurations = ({uid(owner + "-Debug")}, {uid(owner + "-Release")}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
obj("target", f'''isa = PBXNativeTarget; buildConfigurationList = {uid("target-configs")};
    buildPhases = ({uid("sources")}, {uid("frameworks")}, {uid("resources")}, {uid("helper-copy")}, {uid("daemon-copy")}); buildRules = (); dependencies = ({uid("helper-dependency")});
    name = MacNTFS; productName = MacNTFS; productReference = {uid("product")}; productType = "com.apple.product-type.application";''')
obj("helper-target", f'''isa = PBXNativeTarget; buildConfigurationList = {uid("helper-configs")};
    buildPhases = ({uid("helper-sources")}); buildRules = (); dependencies = (); name = MountHelper;
    productName = org.macntfs.MountHelper; productReference = {uid("helper-product")}; productType = "com.apple.product-type.tool";''')
obj("project", f'''isa = PBXProject; attributes = {{ LastUpgradeCheck = 1600; }}; buildConfigurationList = {uid("project-configs")};
    compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, tr, Base);
    mainGroup = {uid("main-group")}; productRefGroup = {uid("products")}; projectDirPath = ""; projectRoot = ""; targets = ({uid("target")}, {uid("helper-target")});''')
(project / "project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n\tobjects = {\n" + "\n".join(objects) + "\n\t};\n\trootObject = " + uid("project") + ";\n}\n")
scheme = project / "xcshareddata/xcschemes/MacNTFS.xcscheme"
scheme.parent.mkdir(parents=True, exist_ok=True)
reference = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target")}" BuildableName="MacNTFS.app" BlueprintName="MacNTFS" ReferencedContainer="container:MacNTFS.xcodeproj"/>'
scheme.write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference}</BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
print(project)
