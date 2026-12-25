# RAR Unpack

RAR Unpack is a free RAR extractor for macOS 14 or later, iOS 17 or later, and iPadOS 17 or later. It has no ads, accounts, analytics, subscriptions, or in-app purchases.

1. Choose a RAR archive. On Mac, you can also drag it onto the archive picker.
2. Choose a save location.
3. Select **Extract archive**. RAR Unpack makes a new folder named after the archive. If that name is already in use, it adds a number.

RAR Unpack supports unencrypted, single-volume RAR and RAR5 archives, including supported solid archives. This release skips self-extracting executables and rejects archives containing links or unsafe paths. It can extract up to 20 GiB across 100,000 archive entries. It uses temporary space while unpacking.

## Build and run

Open `RARUnpack.xcodeproj` in Xcode 26 and select the **RAR Unpack** scheme. Choose **My Mac**, an iPhone, or an iPad as the run destination. The project includes the static library and can build without downloading package dependencies. For a physical iPhone or iPad, select a signing team in **Signing & Capabilities**. Change the default bundle identifier if your team requires a different one.

The separately packaged universal Mac build is signed to run locally and supports Intel and Apple silicon. Public Apple App Store distribution still requires a signing team and submission through App Store Connect. Set the price to Free. [Apple distribution overview](https://developer.apple.com/documentation/technologyoverviews/distribution)

## Privacy

RAR Unpack processes archives on the device. It does not send them or their contents to a server, collect personal data, or track users. It uses the system file picker to access the archive and destination you select. If you choose iCloud Drive or another cloud-backed location, that storage provider may download or sync files according to your settings.

## Source and license

The SwiftUI app is available under the MIT license. The archive reader is [libarchive 3.8.12](https://github.com/libarchive/libarchive/releases/tag/v3.8.12). Its BSD-style license notices, upstream source release, and static library slices are in `Vendor`. The app only enables the RAR and RAR5 readers at runtime.

To regenerate the bundled static library, install CMake, select an Xcode installation with the macOS and iOS SDKs, and run `Scripts/build-libarchive.sh` from the project folder.
