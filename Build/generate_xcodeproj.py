"""Deterministic Xcode project generator for LayLoc from project.yml and workspace sources.

Generates a valid OpenStep/XML plist `LayLoc.xcodeproj/project.pbxproj`,
`project.xcworkspace/contents.xcworkspacedata`, and shared scheme `LayLoc.xcscheme`.
On macOS, `xcodegen generate` can also regenerate directly from `project.yml`.
"""

from __future__ import annotations

import hashlib
import plistlib
from pathlib import Path
from typing import Dict, List


ROOT = Path(__file__).resolve().parents[1]
XCODEPROJ = ROOT / "LayLoc.xcodeproj"


def oid(label: str) -> str:
    return hashlib.sha1(label.encode("utf-8")).hexdigest()[:24].upper()


def file_type(path: Path) -> str:
    ext = path.suffix.lower()
    return {
        ".swift": "sourcecode.swift",
        ".m": "sourcecode.c.objc",
        ".h": "sourcecode.c.h",
        ".plist": "text.plist.xml",
        ".xcassets": "folder.assetcatalog",
        ".strings": "text.plist.strings",
        ".gpx": "text.xml",
    }.get(ext, "text")


def generate() -> None:
    objects: Dict[str, dict] = {}

    app_sources = sorted(
        list((ROOT / "LayLoc").rglob("*.swift"))
        + list((ROOT / "LayLoc").rglob("*.m"))
        + list((ROOT / "LayLoc").rglob("*.h"))
    )
    unit_sources = sorted(
        list((ROOT / "Tests" / "LayLocUnitTests").rglob("*.swift"))
        + list((ROOT / "Tests" / "LayLocIntegrationTests").rglob("*.swift"))
        + list((ROOT / "Tests" / "LayLocPerformanceTests").rglob("*.swift"))
    )
    ui_sources = sorted(list((ROOT / "Tests" / "LayLocUITests").rglob("*.swift")))

    resources_extra = [
        ROOT / "LayLoc" / "Resources" / "Assets.xcassets",
        ROOT / "LayLoc" / "Resources" / "SampleRoutes" / "demo_campus_loop.gpx",
    ]
    zh_strings = ROOT / "LayLoc" / "Resources" / "zh-Hans.lproj" / "Localizable.strings"
    en_strings = ROOT / "LayLoc" / "Resources" / "en.lproj" / "Localizable.strings"
    zh_info = ROOT / "LayLoc" / "Resources" / "zh-Hans.lproj" / "InfoPlist.strings"
    en_info = ROOT / "LayLoc" / "Resources" / "en.lproj" / "InfoPlist.strings"

    app_compile_build_files: List[str] = []
    app_resource_build_files: List[str] = []
    unit_compile_build_files: List[str] = []
    ui_compile_build_files: List[str] = []
    framework_build_files: List[str] = []

    all_file_refs: Dict[str, str] = {}

    def add_file_ref(path: Path, ref_id: str | None = None) -> str:
        rel = path.relative_to(ROOT).as_posix()
        fid = ref_id or oid(f"fileref:{rel}")
        if fid not in objects:
            objects[fid] = {
                "isa": "PBXFileReference",
                "lastKnownFileType": file_type(path),
                "name": path.name,
                "path": rel,
                "sourceTree": "SOURCE_ROOT",
            }
            all_file_refs[rel] = fid
        return fid

    for p in app_sources:
        fid = add_file_ref(p)
        if p.suffix.lower() in (".swift", ".m"):
            bf = oid(f"buildfile:app:{p.relative_to(ROOT).as_posix()}")
            objects[bf] = {"isa": "PBXBuildFile", "fileRef": fid}
            app_compile_build_files.append(bf)

    for p in unit_sources:
        fid = add_file_ref(p)
        bf = oid(f"buildfile:unit:{p.relative_to(ROOT).as_posix()}")
        objects[bf] = {"isa": "PBXBuildFile", "fileRef": fid}
        unit_compile_build_files.append(bf)

    for p in ui_sources:
        fid = add_file_ref(p)
        bf = oid(f"buildfile:ui:{p.relative_to(ROOT).as_posix()}")
        objects[bf] = {"isa": "PBXBuildFile", "fileRef": fid}
        ui_compile_build_files.append(bf)

    for p in resources_extra:
        fid = add_file_ref(p)
        bf = oid(f"buildfile:res:{p.relative_to(ROOT).as_posix()}")
        objects[bf] = {"isa": "PBXBuildFile", "fileRef": fid}
        app_resource_build_files.append(bf)

    # Variant groups for localization
    def add_variant_group(name: str, pairs: list[tuple[str, Path]]) -> None:
        vg_id = oid(f"variant:{name}")
        children = []
        for lang, path in pairs:
            rel = path.relative_to(ROOT).as_posix()
            fid = oid(f"fileref:{rel}")
            objects[fid] = {
                "isa": "PBXFileReference",
                "lastKnownFileType": "text.plist.strings",
                "name": lang,
                "path": rel,
                "sourceTree": "SOURCE_ROOT",
            }
            children.append(fid)
        objects[vg_id] = {
            "isa": "PBXVariantGroup",
            "children": children,
            "name": name,
            "sourceTree": "<group>",
        }
        bf = oid(f"buildfile:variant:{name}")
        objects[bf] = {"isa": "PBXBuildFile", "fileRef": vg_id}
        app_resource_build_files.append(bf)

    add_variant_group("Localizable.strings", [("en", en_strings), ("zh-Hans", zh_strings)])
    add_variant_group("InfoPlist.strings", [("en", en_info), ("zh-Hans", zh_info)])

    # Frameworks
    frameworks_group_children = []
    for fw in ["Security.framework", "MapKit.framework", "CoreLocation.framework", "AppIntents.framework"]:
        fid = oid(f"fw:{fw}")
        objects[fid] = {
            "isa": "PBXFileReference",
            "lastKnownFileType": "wrapper.framework",
            "name": fw,
            "path": f"System/Library/Frameworks/{fw}",
            "sourceTree": "SDKROOT",
        }
        frameworks_group_children.append(fid)
        bf = oid(f"buildfile:fw:{fw}")
        objects[bf] = {"isa": "PBXBuildFile", "fileRef": fid}
        framework_build_files.append(bf)

    # Product references
    app_prod = oid("prod:LayLoc.app")
    unit_prod = oid("prod:LayLocUnitTests.xctest")
    ui_prod = oid("prod:LayLocUITests.xctest")
    objects[app_prod] = {"isa": "PBXFileReference", "explicitFileType": "wrapper.application", "includeInIndex": 0, "path": "LayLoc.app", "sourceTree": "BUILT_PRODUCTS_DIR"}
    objects[unit_prod] = {"isa": "PBXFileReference", "explicitFileType": "wrapper.cfbundle", "includeInIndex": 0, "path": "LayLocUnitTests.xctest", "sourceTree": "BUILT_PRODUCTS_DIR"}
    objects[ui_prod] = {"isa": "PBXFileReference", "explicitFileType": "wrapper.cfbundle", "includeInIndex": 0, "path": "LayLocUITests.xctest", "sourceTree": "BUILT_PRODUCTS_DIR"}

    # Info.plist ref
    info_ref = add_file_ref(ROOT / "LayLoc" / "Resources" / "Info.plist")
    _ = info_ref

    # Groups
    products_group = oid("group:Products")
    objects[products_group] = {"isa": "PBXGroup", "children": [app_prod, unit_prod, ui_prod], "name": "Products", "sourceTree": "<group>"}

    frameworks_group = oid("group:Frameworks")
    objects[frameworks_group] = {"isa": "PBXGroup", "children": frameworks_group_children, "name": "Frameworks", "sourceTree": "<group>"}

    sources_group = oid("group:Sources")
    objects[sources_group] = {
        "isa": "PBXGroup",
        "children": list(all_file_refs.values()) + [oid("variant:Localizable.strings"), oid("variant:InfoPlist.strings")],
        "name": "Sources",
        "sourceTree": "<group>",
    }

    main_group = oid("group:Main")
    objects[main_group] = {"isa": "PBXGroup", "children": [sources_group, frameworks_group, products_group], "sourceTree": "<group>"}

    # Build phases
    app_sources_phase = oid("phase:app:sources")
    app_fw_phase = oid("phase:app:frameworks")
    app_res_phase = oid("phase:app:resources")
    objects[app_sources_phase] = {"isa": "PBXSourcesBuildPhase", "buildActionMask": 2147483647, "files": app_compile_build_files, "runOnlyForDeploymentPostprocessing": 0}
    objects[app_fw_phase] = {"isa": "PBXFrameworksBuildPhase", "buildActionMask": 2147483647, "files": framework_build_files, "runOnlyForDeploymentPostprocessing": 0}
    objects[app_res_phase] = {"isa": "PBXResourcesBuildPhase", "buildActionMask": 2147483647, "files": app_resource_build_files, "runOnlyForDeploymentPostprocessing": 0}

    unit_sources_phase = oid("phase:unit:sources")
    objects[unit_sources_phase] = {"isa": "PBXSourcesBuildPhase", "buildActionMask": 2147483647, "files": unit_compile_build_files, "runOnlyForDeploymentPostprocessing": 0}

    ui_sources_phase = oid("phase:ui:sources")
    objects[ui_sources_phase] = {"isa": "PBXSourcesBuildPhase", "buildActionMask": 2147483647, "files": ui_compile_build_files, "runOnlyForDeploymentPostprocessing": 0}

    # Build configurations
    base_settings = {
        "CLANG_ENABLE_MODULES": "YES",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "EXCLUDED_ARCHS[sdk=iphonesimulator*]": "x86_64",
        "IPHONEOS_DEPLOYMENT_TARGET": "16.0",
        "SDKROOT": "iphoneos",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    proj_debug = oid("cfg:proj:Debug")
    proj_release = oid("cfg:proj:Release")
    objects[proj_debug] = {"isa": "XCBuildConfiguration", "buildSettings": {**base_settings, "DEBUG_INFORMATION_FORMAT": "dwarf", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"}, "name": "Debug"}
    objects[proj_release] = {"isa": "XCBuildConfiguration", "buildSettings": {**base_settings, "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_COMPILATION_MODE": "wholemodule"}, "name": "Release"}
    proj_cfg_list = oid("cfglist:proj")
    objects[proj_cfg_list] = {"isa": "XCConfigurationList", "buildConfigurations": [proj_debug, proj_release], "defaultConfigurationIsVisible": 0, "defaultConfigurationName": "Release"}

    app_settings = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_STYLE": "Automatic",
        "INFOPLIST_FILE": "LayLoc/Resources/Info.plist",
        "PRODUCT_BUNDLE_IDENTIFIER": "dev.layloc.ios",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SWIFT_OBJC_BRIDGING_HEADER": "LayLoc/Protocol/ObjC/LayLoc-Bridging-Header.h",
    }
    app_debug = oid("cfg:app:Debug")
    app_release = oid("cfg:app:Release")
    objects[app_debug] = {"isa": "XCBuildConfiguration", "buildSettings": app_settings, "name": "Debug"}
    objects[app_release] = {"isa": "XCBuildConfiguration", "buildSettings": app_settings, "name": "Release"}
    app_cfg_list = oid("cfglist:app")
    objects[app_cfg_list] = {"isa": "XCConfigurationList", "buildConfigurations": [app_debug, app_release], "defaultConfigurationIsVisible": 0, "defaultConfigurationName": "Release"}

    unit_settings = {
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "GENERATE_INFOPLIST_FILE": "YES",
        "PRODUCT_BUNDLE_IDENTIFIER": "dev.layloc.ios.tests",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SWIFT_OBJC_BRIDGING_HEADER": "LayLoc/Protocol/ObjC/LayLoc-Bridging-Header.h",
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/LayLoc.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/LayLoc",
    }
    unit_debug = oid("cfg:unit:Debug")
    unit_release = oid("cfg:unit:Release")
    objects[unit_debug] = {"isa": "XCBuildConfiguration", "buildSettings": unit_settings, "name": "Debug"}
    objects[unit_release] = {"isa": "XCBuildConfiguration", "buildSettings": unit_settings, "name": "Release"}
    unit_cfg_list = oid("cfglist:unit")
    objects[unit_cfg_list] = {"isa": "XCConfigurationList", "buildConfigurations": [unit_debug, unit_release], "defaultConfigurationIsVisible": 0, "defaultConfigurationName": "Release"}

    ui_settings = {
        "GENERATE_INFOPLIST_FILE": "YES",
        "PRODUCT_BUNDLE_IDENTIFIER": "dev.layloc.ios.uitests",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "TEST_TARGET_NAME": "LayLoc",
    }
    ui_debug = oid("cfg:ui:Debug")
    ui_release = oid("cfg:ui:Release")
    objects[ui_debug] = {"isa": "XCBuildConfiguration", "buildSettings": ui_settings, "name": "Debug"}
    objects[ui_release] = {"isa": "XCBuildConfiguration", "buildSettings": ui_settings, "name": "Release"}
    ui_cfg_list = oid("cfglist:ui")
    objects[ui_cfg_list] = {"isa": "XCConfigurationList", "buildConfigurations": [ui_debug, ui_release], "defaultConfigurationIsVisible": 0, "defaultConfigurationName": "Release"}

    # Targets & dependencies
    app_target = oid("target:LayLoc")
    unit_target = oid("target:LayLocUnitTests")
    ui_target = oid("target:LayLocUITests")

    app_proxy = oid("proxy:LayLoc")
    objects[app_proxy] = {"isa": "PBXContainerItemProxy", "containerPortal": oid("project:LayLoc"), "proxyType": 1, "remoteGlobalIDString": app_target, "remoteInfo": "LayLoc"}
    dep_unit = oid("dep:unit")
    dep_ui = oid("dep:ui")
    objects[dep_unit] = {"isa": "PBXTargetDependency", "target": app_target, "targetProxy": app_proxy}
    objects[dep_ui] = {"isa": "PBXTargetDependency", "target": app_target, "targetProxy": app_proxy}

    objects[app_target] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": app_cfg_list,
        "buildPhases": [app_sources_phase, app_fw_phase, app_res_phase],
        "buildRules": [],
        "dependencies": [],
        "name": "LayLoc",
        "productName": "LayLoc",
        "productReference": app_prod,
        "productType": "com.apple.product-type.application",
    }
    objects[unit_target] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": unit_cfg_list,
        "buildPhases": [unit_sources_phase],
        "buildRules": [],
        "dependencies": [dep_unit],
        "name": "LayLocUnitTests",
        "productName": "LayLocUnitTests",
        "productReference": unit_prod,
        "productType": "com.apple.product-type.bundle.unit-test",
    }
    objects[ui_target] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": ui_cfg_list,
        "buildPhases": [ui_sources_phase],
        "buildRules": [],
        "dependencies": [dep_ui],
        "name": "LayLocUITests",
        "productName": "LayLocUITests",
        "productReference": ui_prod,
        "productType": "com.apple.product-type.bundle.ui-testing",
    }

    proj_id = oid("project:LayLoc")
    objects[proj_id] = {
        "isa": "PBXProject",
        "attributes": {"BuildIndependentTargetsInParallel": 1, "LastUpgradeCheck": "1540"},
        "buildConfigurationList": proj_cfg_list,
        "compatibilityVersion": "Xcode 14.0",
        "developmentRegion": "en",
        "hasScannedForEncodings": 0,
        "knownRegions": ["en", "zh-Hans", "Base"],
        "mainGroup": main_group,
        "productRefGroup": products_group,
        "projectDirPath": "",
        "projectRoot": "",
        "targets": [app_target, unit_target, ui_target],
    }

    pbx = {
        "archiveVersion": 1,
        "classes": {},
        "objectVersion": 56,
        "objects": objects,
        "rootObject": proj_id,
    }

    XCODEPROJ.mkdir(parents=True, exist_ok=True)
    with (XCODEPROJ / "project.pbxproj").open("wb") as f:
        plistlib.dump(pbx, f, fmt=plistlib.FMT_XML, sort_keys=True)

    ws = XCODEPROJ / "project.xcworkspace"
    ws.mkdir(parents=True, exist_ok=True)
    (ws / "contents.xcworkspacedata").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n<Workspace version = "1.0">\n   <FileRef location = "self:"></FileRef>\n</Workspace>\n',
        encoding="utf-8",
    )

    schemes_dir = XCODEPROJ / "xcshareddata" / "xcschemes"
    schemes_dir.mkdir(parents=True, exist_ok=True)
    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1540" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{app_target}" BuildableName = "LayLoc.app" BlueprintName = "LayLoc" ReferencedContainer = "container:LayLoc.xcodeproj"></BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{unit_target}" BuildableName = "LayLocUnitTests.xctest" BlueprintName = "LayLocUnitTests" ReferencedContainer = "container:LayLoc.xcodeproj"></BuildableReference>
         </TestableReference>
         <TestableReference skipped = "NO">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{ui_target}" BuildableName = "LayLocUITests.xctest" BlueprintName = "LayLocUITests" ReferencedContainer = "container:LayLoc.xcodeproj"></BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{app_target}" BuildableName = "LayLoc.app" BlueprintName = "LayLoc" ReferencedContainer = "container:LayLoc.xcodeproj"></BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
"""
    (schemes_dir / "LayLoc.xcscheme").write_text(scheme_xml, encoding="utf-8")
    print(f"Generated Xcode project at {XCODEPROJ} ({len(app_sources)} app files, {len(unit_sources)} unit/integ/perf test files, {len(ui_sources)} UI test files)")


if __name__ == "__main__":
    generate()
