set -eu
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun swiftc -sdk "$sdk" -target arm64-apple-ios26.0 -default-isolation MainActor -swift-version 5 -parse-as-library -module-cache-path "$PWD/swiftcache" code/*.swift -o Acceptance
