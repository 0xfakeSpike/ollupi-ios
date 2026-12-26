# Ollupi iOS

Continue your [Ollupi Desktop](https://github.com/ollupi/ollupi-desktop) conversations on iPhone. Check active work across workspaces, read streaming replies optimized for small screens, and handle approvals while away from your desk.

[Install on iPhone](#install-on-iphone) · [Try the simulator](#try-the-simulator) · [Connect](#connect-to-your-gateway) · [Development](#development)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/home-dark.jpg">
    <img src="docs/screenshots/home-light.jpg" width="31%" alt="Super Agent home screen">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/inbox-dark.jpg">
    <img src="docs/screenshots/inbox-light.jpg" width="31%" alt="Conversation inbox">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/chat-dark.jpg">
    <img src="docs/screenshots/chat-light.jpg" width="31%" alt="Streaming chat screen">
  </picture>
</p>

## Install on iPhone

Requires an iPhone running **iOS 27+**, Xcode with the **iOS 27 SDK**, and a reachable [Ollupi gateway](https://github.com/0xfakeSpike/ollupi).

1. Clone this repository or download the [latest release source](https://github.com/ollupi/ollupi-ios/releases/latest).
2. Open `Ollupi/Ollupi.xcodeproj` in Xcode. The local `OllupiProtocol` Swift package resolves automatically.
3. Select the **Ollupi** target → **Signing & Capabilities** and choose your development team.
4. Connect your iPhone, select it as the run destination, and press **⌘R**.

## Try the simulator

Each [GitHub Release](https://github.com/ollupi/ollupi-ios/releases/latest) includes an `arm64` iOS Simulator build (`Ollupi-iOS-<version>-arm64-simulator.zip`) and `SHA256SUMS`.

```sh
shasum -a 256 -c SHA256SUMS &&
unzip Ollupi-iOS-1.0.21-arm64-simulator.zip &&
xcrun simctl install booted Ollupi.app &&
xcrun simctl launch booted ai.ollupi.ios
```

## Connect to your gateway

1. Enter the same **gateway address (`服务器地址`)** and **user token (`用户令牌`)** used on Desktop (tap **粘贴** to paste from the clipboard).
2. If your gateway sits behind **Cloudflare Access**, enable the toggle and fill in both **Client ID** and **Client Secret**.
3. Tap **连接服务器**. Credentials are stored in the device Keychain.

Hostnames such as `gateway.example.com` default to `wss://`, and `https://` converts to `wss://`. Plain `ws://` is allowed only on loopback. On an iPhone, use a hostname the phone can reach rather than `localhost`.

## Features

- **Floating glass shell** — Three tabs (**对话** · **Super Agent** · **设置**), floating workspace pill with live connection status dot, a separate search button, top fade wash to prevent scroll overlap, and a detached bottom-right compose button.
- **Live Dusk Wolf** — The Super Agent tab draws the wolf from its 3D rig on-device. Tap to greet it, or drag over the wolf in Settings to turn its head. Settings also controls appearance and motion.
- **Draft-first new conversations** — Tapping compose opens a local draft immediately with workspace and model selectors above the composer. The thread is created on the gateway only after you send the first message.
- **Mobile-first reading & Markdown** — Compact Dusk typography (`15pt` body, Dynamic Type scaling), hanging-indent lists, styled blockquotes, dividers, horizontally scrollable tables, inline code pills, and compact code blocks.
- **Collapsed reasoning & activity** — Reasoning streams, tool calls, and subagent reports (`agentReport`) fold into single-line disclosures by default. Approvals and questions stay visible above the composer and never fold away.
- **Focused inbox** — Workspace labels appear only under **全部对话**. Inside a single workspace, idle threads collapse into crisp single-line rows with inline timestamps.
- **Offline cache & diagnostics** — Per-profile SQLite cache keeps conversations and drafts readable offline. **设置 → 网络诊断** reports connection, request, and send-ack latency without leaking message text or credentials.

## Development

The app uses **Swift 6**, **SwiftUI**, and the local [OllupiProtocol](OllupiProtocol/) package for WebSocket JSON-RPC.

| Area | Entry points |
| --- | --- |
| Design system & glass chrome | [DesignSystem.swift](Ollupi/Ollupi/DesignSystem.swift) |
| App shell & tabs | [OllupiApp.swift](Ollupi/Ollupi/OllupiApp.swift), [AppTabs.swift](Ollupi/Ollupi/AppTabs.swift), [DuskWolf.swift](Ollupi/Ollupi/DuskWolf.swift) |
| Connection & session | [ConnectionView.swift](Ollupi/Ollupi/ConnectionView.swift), [GatewayController.swift](Ollupi/Ollupi/GatewayController.swift) |
| Inbox, workspaces & settings | [ThreadListView.swift](Ollupi/Ollupi/ThreadListView.swift), [ThreadListStore.swift](Ollupi/Ollupi/ThreadListStore.swift), [SettingsTab.swift](Ollupi/Ollupi/SettingsTab.swift) |
| Chat, composer & Markdown | [ThreadDetailView.swift](Ollupi/Ollupi/ThreadDetailView.swift), [ItemRowView.swift](Ollupi/Ollupi/ItemRowView.swift), [ThreadDetailStore.swift](Ollupi/Ollupi/ThreadDetailStore.swift) |
| Approvals & questions | [ApprovalSheet.swift](Ollupi/Ollupi/ApprovalSheet.swift), [UserInputSheet.swift](Ollupi/Ollupi/UserInputSheet.swift) |

### Verify & build

```sh
# Fast typecheck (protocol + app)
bash Ollupi/verify-ios.sh

# Build simulator app bundle (outputs Ollupi/.build/Ollupi.app)
bash Ollupi/build-app-sim.sh

# Run Swift package tests & loopback integration tests
(cd OllupiProtocol && swift test)
bash Tests/run.sh
```

`Tests/run.sh` requires Go and a sibling `../ollupi` checkout. It uses synthetic credentials against a temporary loopback server.

### Update the protocol

```sh
cp ../ollupi/gateway/protocol.schema.json contract/
cd OllupiProtocol
swift run OllupiProtocolCodegen ../contract/protocol.schema.json Sources/OllupiProtocol/Generated/Generated.swift
```

Update `protocolSHA256` in [Contract.swift](OllupiProtocol/Sources/OllupiProtocol/Contract.swift) to the digest printed by the generator.
