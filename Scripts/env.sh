# Command Line Tools 27 lack the SwiftUI macro plugin, so build against the 26.5 SDK when it is there;
# otherwise use the SDK of the selected Xcode or Command Line Tools.
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
[ -d "$SDK" ] || SDK=$(xcrun --sdk macosx --show-sdk-path)
