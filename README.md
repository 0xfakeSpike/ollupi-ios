# Ollupi iOS

Continue your [Ollupi Desktop](https://github.com/0xfakeSpike/ollupi-desktop) conversations on iPhone. Ask Super Agent for an update across workspaces, read streaming replies, and approve actions while you're away from your computer.

[Install on iPhone](#install-on-iphone) · [Try the simulator](#try-the-simulator) · [Connect to your gateway](#connect-to-your-gateway)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/home-dark.jpg">
    <img src="docs/screenshots/home-light.jpg" width="31%" alt="Super Agent home with suggestions for reviewing progress and planning work">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/inbox-dark.jpg">
    <img src="docs/screenshots/inbox-light.jpg" width="31%" alt="Conversation list with a pending approval above active and recent conversations">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/chat-dark.jpg">
    <img src="docs/screenshots/chat-light.jpg" width="31%" alt="A weekly review conversation with a follow-up checklist and copy buttons">
  </picture>
</p>

*Super Agent, the conversation list, and a chat. These previews use sample data rendered at iPhone width with Mac Catalyst.*

## Install on iPhone

You need an iPhone running iOS 27 or later, Xcode with the iOS 27 SDK, and access to an [Ollupi gateway](https://github.com/0xfakeSpike/ollupi).

1. [Download the source](https://github.com/0xfakeSpike/ollupi-ios/archive/refs/tags/v1.0.11.zip) and unzip it, or clone this repository.
2. Open `Ollupi/Ollupi.xcodeproj` in Xcode. The local `OllupiProtocol` package builds automatically.
3. Select the **Ollupi** target and choose your development team under **Signing & Capabilities**.
4. Connect your iPhone, enable Developer Mode if prompted, select the phone as the run destination, and press **⌘R**.

## Try the simulator

The [v1.0.11 release](https://github.com/0xfakeSpike/ollupi-ios/releases/tag/v1.0.11) includes an arm64 build for the iOS Simulator on Apple Silicon. For a physical iPhone, use the [signed build steps](#install-on-iphone) above.

Download the [simulator ZIP](https://github.com/0xfakeSpike/ollupi-ios/releases/download/v1.0.11/Ollupi-iOS-1.0.11-arm64-simulator.zip) and [SHA256SUMS](https://github.com/0xfakeSpike/ollupi-ios/releases/download/v1.0.11/SHA256SUMS) into the same folder. Start an iOS 27 simulator in Xcode, then run these commands in that folder.

```sh
shasum -a 256 -c SHA256SUMS &&
unzip Ollupi-iOS-1.0.11-arm64-simulator.zip &&
xcrun simctl install booted Ollupi.app &&
xcrun simctl launch booted ai.ollupi.ios
```

## Connect to your gateway

1. Enter the same gateway address (**服务器地址**) and user token (**用户令牌**) you use on Desktop.
2. If your gateway uses **Cloudflare Access**, turn it on and enter both the service token's **Client ID** and **Client Secret**.
3. Tap **连接服务器**. After a successful connection, the app saves the profile in the device Keychain. Changing the saved address clears the credential fields.

<details>
<summary>Show the connection screen</summary>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/login-dark.jpg">
  <img src="docs/screenshots/login-light.jpg" width="260" alt="Connection form with gateway address, user token, and optional Cloudflare Access">
</picture>

</details>

A hostname such as `gateway.example.com` defaults to `wss://`. The app also converts `https://` to `wss://`. Plain `ws://` works only on loopback. On an iPhone, `localhost` points to the phone. Use a gateway hostname the phone can reach.

## Work from your phone

- **Super Agent** shares your current conversation with Desktop when both devices use the same gateway and account. Tap a suggestion to edit it before sending. Your first message creates the conversation.
- **Conversations (对话)** puts pending requests first, followed by active conversations and history grouped by date. Tap the title to switch workspaces, the magnifying glass to search by title or workspace, or the compose icon to start a conversation. Pull down to refresh.
- **Approvals and questions** appear above the composer. Tap **查看审批** to review an action and its arguments or **回答问题** to respond. The tab badge counts conversations awaiting action across workspaces, excluding Super Agent.
- **Chat** shows replies, agent reports, notices, and errors. Reasoning and tool logs stay hidden. Tap **停止** to stop a running turn or the copy icon to copy a reply with its original Markdown.
- **Models** can be changed from the menu at the top of a chat. The selection takes effect on your next send and stays with the conversation. Running and queued turns keep their original models.
- **Radar** cards show the source account, post excerpt, and photo count when available. Open the original post or expand the card to see why it was routed to you.

## Offline access and troubleshooting

The app keeps a separate, device-protected SQLite cache for each connection profile. You can read cached messages and resume drafts offline. To fetch an older conversation on demand, open it while connected.

Tap the title in **对话** to open the workspace picker.

- **网络诊断** shows connection, request, and send acknowledgment times. Shared diagnostics omit message text and credentials.
- **断开连接** disconnects and stops automatic sign-in. Cached conversations and drafts stay on the device.
- To remove the saved profile and **all local conversation caches and drafts**, disconnect first, then tap **忘记此服务器** on the connection screen.

<details>
<summary>How conversations sync</summary>

The app checks the connection when it returns to the foreground and reconnects if the gateway fails a three-second check. Automatic prefetch runs in the foreground.

The app combines workspace lists locally. It starts with 20 conversations from the selected workspace and checks recent conversations by update time. On an unconstrained, unmetered connection, it also fetches older pages. A partial or failed scan preserves unmatched cached rows.

</details>

## Development

The [SwiftUI app](Ollupi/Ollupi/) uses Swift 6 and the local [OllupiProtocol package](OllupiProtocol/) for WebSocket JSON-RPC. The [protocol schema](contract/protocol.schema.json) matches [Ollupi v0.35.46](https://github.com/0xfakeSpike/ollupi/releases/tag/v0.35.46).

| Area | Entry points |
| --- | --- |
| Connection and session | [ConnectionView](Ollupi/Ollupi/ConnectionView.swift), [GatewayController](Ollupi/Ollupi/GatewayController.swift) |
| Workspaces and conversations | [ThreadListView](Ollupi/Ollupi/ThreadListView.swift), [ThreadListStore](Ollupi/Ollupi/ThreadListStore.swift) |
| Chat and streaming | [ThreadDetailView](Ollupi/Ollupi/ThreadDetailView.swift), [ThreadDetailStore](Ollupi/Ollupi/ThreadDetailStore.swift) |
| Requests | [ApprovalSheet](Ollupi/Ollupi/ApprovalSheet.swift), [UserInputSheet](Ollupi/Ollupi/UserInputSheet.swift) |

### Run tests

From the repository root, run the Swift package tests and the integration suite.

```sh
(cd OllupiProtocol && swift test)
bash Tests/run.sh
```

The integration suite requires Go and a sibling `../ollupi` checkout. It uses synthetic credentials and a temporary WebSocket server on loopback port 49381 to test the handshake, thread operations, approvals, user input, and streamed replies.

To build the simulator bundle from source, run `bash Ollupi/build-app-sim.sh` with the iOS 27.2 SDK installed.

### Update the protocol

Run the generator from a checkout with the gateway repository at `../ollupi`.

```sh
cp ../ollupi/gateway/protocol.schema.json contract/
cd OllupiProtocol
swift run OllupiProtocolCodegen ../contract/protocol.schema.json Sources/OllupiProtocol/Generated/Generated.swift
```

Set `protocolSHA256` in [Contract.swift](OllupiProtocol/Sources/OllupiProtocol/Contract.swift) to the digest printed by the generator.
