# Third-Party Notices

**BreezeMusic-iOS** is licensed under the GNU General Public License v3.0 (GPL-3.0).
This project incorporates or references open-source research and libraries from the community. We gratefully acknowledge the following projects and their authors:

---

## 1. Protocol & Interaction Design Research References

* **MakcRe/KuGouMusicApi**
  * Repository: https://github.com/MakcRe/KuGouMusicApi
  * License: MIT License (`Copyright (c) 2023 MakcRe`)
  * Note: The client-side networking and signing stack in `BreezeKugouKit` is an independent pure-Swift implementation informed by protocol research from `MakcRe/KuGouMusicApi` (no Node.js server runtime is bundled). Standalone verification helper assets under `App/Resources/verification/` preserve the upstream MIT license notice in `App/Resources/verification/LICENSE`.
* **lisalee23042605/kgmusicbot**
  * Repository: https://github.com/lisalee23042605/kgmusicbot
  * Note: Referenced for binary cover/lyric metadata embedding architecture; reimplemented independently in pure Swift.
* **umr-xiaomai/kgka_Music_hl** & **zzyoxml/md3Music**
  * Note: Studied for UI and account-flow interaction design inspiration. Their source code and assets are not linked into or bundled with the iOS build.

---

## 2. Core Open-Source Dependencies (iOS / Swift / C++)

### Audio Decoding & Codec Ecosystem
* **SFBAudioEngine** (`https://github.com/sbooth/SFBAudioEngine`, `0.15.0+`)
  * License: MIT License (`Copyright (c) Stephen F. Booth`)
  * Transitive open-source audio codec and metadata components pulled via Swift Package Manager by `SFBAudioEngine` include:
    * **FLAC** (`xiph/flac`) — BSD-3-Clause
    * **Ogg / Vorbis / Opus / Speex** (`xiph`) — BSD-3-Clause
    * **WavPack** — BSD-3-Clause
    * **Monkey's Audio (`CXXMonkeysAudio`)** — BSD-3-Clause
    * **TagLib (`CXXTagLib`)** — LGPL-2.1 / MPL-1.1
    * **DUMB (`CDUMB`)** — DUMB / BSD-style Permissive License
    * **libsndfile**, **mpg123**, **LAME**, **Musepack**, **True Audio (`tta-cpp`)** — LGPL-2.1+ / BSD (compatible with GPL-3.0 distribution of BreezeMusic-iOS)
    * **AVFAudioExtensions / CXXAudioRingBuffer / CXXMessageQueue / CXXQueue** — MIT License

### Build & Packaging Tooling (Development / CI Only, Not Linked Into Binary)
* **XcodeGen** (`https://github.com/yonaskolb/XcodeGen`) — MIT License
* **ldid** — GPL-3.0 / Procursus fork (used only in CI for ad-hoc entitlements pseudo-signing)

### Apple System Frameworks & Libraries
* Uses standard Apple iOS / iPadOS SDK frameworks and system libraries (`SwiftUI`, `UIKit`, `Observation`, `AVFoundation`, `AVKit`, `AudioToolbox`, `Accelerate`, `CoreFoundation`, `CoreMedia`, `CoreVideo`, `CoreGraphics`, `CoreText`, `MediaPlayer`, `Metal`, `MetalKit`, `Photos`, `PhotosUI`, `Security`, `CryptoKit`, `CommonCrypto`, `WebKit`, `BackgroundTasks`, `ActivityKit`, `WidgetKit`, `AppIntents`, `UniformTypeIdentifiers`, `Network`, `ImageIO`, `LinkPresentation`, `UserNotifications`, `ObjectiveC`, `libz`, `libc++`, `libsqlite3`).

Exact Swift Package dependency constraints are declared in `project.yml` and `Packages/*/Package.swift`. Additional third-party asset license notices are preserved alongside the corresponding assets (such as `App/Resources/verification/LICENSE`).
