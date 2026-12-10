#!/usr/bin/env python3
"""Generate a minimal Xcode project for VeltrixMobile."""
from __future__ import annotations

import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PROJ = ROOT / 'VeltrixMobile.xcodeproj'
PBX = PROJ / 'project.pbxproj'
TEAM = '3P3Y8A46T6'
BUNDLE = 'com.veltrix.mobile'
PRODUCT = 'VeltrixMobile'


def nid() -> str:
    return uuid.uuid4().hex[:24].upper()


def main():
    ids = {k: nid() for k in (
        'project', 'target', 'sources', 'resources', 'frameworks', 'product',
        'root', 'app_group', 'products', 'app_swift_ref', 'content_ref', 'info_ref',
        'app_swift_build', 'content_build',
        'cfg_list_proj', 'cfg_list_tgt', 'dbg_proj', 'rel_proj', 'dbg_tgt', 'rel_tgt',
    )}
    PROJ.mkdir(parents=True, exist_ok=True)
    pb = f'''// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
		{ids['app_swift_build']} /* VeltrixMobileApp.swift in Sources */ = {{isa = PBXBuildFile; fileRef = {ids['app_swift_ref']} /* VeltrixMobileApp.swift */; }};
		{ids['content_build']} /* ContentView.swift in Sources */ = {{isa = PBXBuildFile; fileRef = {ids['content_ref']} /* ContentView.swift */; }};
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		{ids['app_swift_ref']} /* VeltrixMobileApp.swift */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = VeltrixMobileApp.swift; sourceTree = "<group>"; }};
		{ids['content_ref']} /* ContentView.swift */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ContentView.swift; sourceTree = "<group>"; }};
		{ids['info_ref']} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};
		{ids['product']} /* {PRODUCT}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {PRODUCT}.app; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{ids['frameworks']} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{ids['root']} = {{
			isa = PBXGroup;
			children = (
				{ids['app_group']} /* App */,
				{ids['products']} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{ids['app_group']} /* App */ = {{
			isa = PBXGroup;
			children = (
				{ids['app_swift_ref']} /* VeltrixMobileApp.swift */,
				{ids['content_ref']} /* ContentView.swift */,
				{ids['info_ref']} /* Info.plist */,
			);
			path = App;
			sourceTree = "<group>";
		}};
		{ids['products']} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{ids['product']} /* {PRODUCT}.app */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{ids['target']} /* {PRODUCT} */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {ids['cfg_list_tgt']} /* Build configuration list for PBXNativeTarget "{PRODUCT}" */;
			buildPhases = (
				{ids['sources']} /* Sources */,
				{ids['frameworks']} /* Frameworks */,
				{ids['resources']} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = {PRODUCT};
			productName = {PRODUCT};
			productReference = {ids['product']} /* {PRODUCT}.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{ids['project']} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
				TargetAttributes = {{
					{ids['target']} = {{
						CreatedOnToolsVersion = 16.0;
					}};
				}};
			}};
			buildConfigurationList = {ids['cfg_list_proj']} /* Build configuration list for PBXProject "{PRODUCT}" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = "zh-Hans";
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
				"zh-Hans",
			);
			mainGroup = {ids['root']};
			productRefGroup = {ids['products']} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{ids['target']} /* {PRODUCT} */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{ids['resources']} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{ids['sources']} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{ids['app_swift_build']} /* VeltrixMobileApp.swift in Sources */,
				{ids['content_build']} /* ContentView.swift in Sources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		{ids['dbg_proj']} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_TESTABILITY = YES;
				IPHONEOS_DEPLOYMENT_TARGET = 17.0;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = iphoneos;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
			}};
			name = Debug;
		}};
		{ids['rel_proj']} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				IPHONEOS_DEPLOYMENT_TARGET = 17.0;
				SDKROOT = iphoneos;
				SWIFT_COMPILATION_MODE = wholemodule;
				VALIDATE_PRODUCT = YES;
			}};
			name = Release;
		}};
		{ids['dbg_tgt']} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				CODE_SIGN_IDENTITY = "Apple Development";
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 1;
				DEVELOPMENT_TEAM = {TEAM};
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = App/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = 1.0;
				PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE};
				PRODUCT_NAME = "$(TARGET_NAME)";
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				SUPPORTS_MACCATALYST = NO;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Debug;
		}};
		{ids['rel_tgt']} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				CODE_SIGN_IDENTITY = "Apple Development";
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 1;
				DEVELOPMENT_TEAM = {TEAM};
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = App/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MARKETING_VERSION = 1.0;
				PRODUCT_BUNDLE_IDENTIFIER = {BUNDLE};
				PRODUCT_NAME = "$(TARGET_NAME)";
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				SUPPORTS_MACCATALYST = NO;
				SWIFT_VERSION = 5.0;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{ids['cfg_list_proj']} /* Build configuration list for PBXProject "{PRODUCT}" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ids['dbg_proj']} /* Debug */,
				{ids['rel_proj']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Debug;
		}};
		{ids['cfg_list_tgt']} /* Build configuration list for PBXNativeTarget "{PRODUCT}" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ids['dbg_tgt']} /* Debug */,
				{ids['rel_tgt']} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Debug;
		}};
/* End XCConfigurationList section */
	}};
	rootObject = {ids['project']} /* Project object */;
}}
'''
    PBX.write_text(pb, encoding='utf-8')
    print('Wrote', PBX)


if __name__ == '__main__':
    main()
