# Ollupi iOS

A thin iOS client for the Ollupi gateway: connect, pick a workspace, browse
threads, chat with streaming replies, and answer tool approvals and
`request_user_input` prompts.

- **Platform**: iOS 27+, SwiftUI, Swift 6 language mode
- **Transport**: WebSocket JSON-RPC (see `contract/protocol.schema.json`)
- **Protocol library**: `OllupiProtocol/` — generated types + `GatewaySession`
  (connect/reconnect loop), `GatewayClient` (RPC calls), local Swift package
  referenced by the Xcode project

## Layout

```
OllupiProtocol/          Swift package: protocol types, JSON-RPC peer,
                         session/client, codegen. build.sh builds + tests it.
Ollupi/
  Ollupi.xcodeproj       App project (local package ref → ../OllupiProtocol)
  Ollupi/                App sources:
    OllupiApp.swift        @main, RootView (connection vs. split view)
    ConnectionView.swift   gateway URL, user token and optional Access credentials
    ConnectionSettings.swift  device-only Keychain connection profile
    GatewayController.swift   session lifecycle, event fan-out, RPC actions
    ThreadListStore.swift     workspaces + paged thread list
    ThreadDetailStore.swift   thread items/turns with delta merging
    ThreadListView.swift      workspace picker, thread list, new thread
    ThreadDetailView.swift    chat history, composer, stop button
    ItemRowView.swift         messages, Radar cards and request notices
    ApprovalSheet.swift       tool approval decisions
    UserInputSheet.swift      question answering (options or free text)
  verify-ios.sh          Typechecks app + protocol for iOS (see below)
```

## Building

Open `Ollupi/Ollupi.xcodeproj` in Xcode and run on an iOS 27 device or
simulator. The `OllupiProtocol` local package builds automatically.

## Connecting

Use the same user token and gateway URL as the desktop client. A hostname
defaults to WSS. HTTPS is converted to WSS. Plain WS is limited to loopback
for local development. On a physical phone, loopback points to the phone.

If the gateway is protected by Cloudflare Access, enter both service token
fields. After a successful handshake the profile is saved in the device
Keychain. Changing the saved address clears the credential fields.
Use the menu in the thread list to disconnect or refresh.

## Offline reading and sync

The app restores the saved profile unless you disconnected manually. A device-protected
SQLite cache stores workspace and thread indexes, drafts and message pages separately
for each connection profile. Disconnect keeps these files. Forgetting the server removes
all local conversation caches and drafts.

All conversations is a local view. Every list request is scoped to a workspace.
The selected workspace gets its first 20 rows first. The app checks recent details
by update time before filling older pages on an unconstrained, unmetered connection.
Automatic prefetch runs while the app is in the foreground. Open an older conversation
to fetch it on demand. A failed or partial scan preserves unmatched cached rows.

On return to the foreground, a three-second gateway check triggers reconnection if
the socket is stale. Open 网络诊断 in the workspace picker to compare connection,
request and send acknowledgment times. Shared diagnostics omit message text and credentials.

## Super Agent

The Super Agent tab resumes your current conversation across iOS and Desktop
when both use the same gateway and user. The first message creates it.
Ollupi v0.35.44 keeps one current conversation even when two devices send
at once. Existing conversations remain searchable in Desktop.

## Reading conversations on iPhone

The 对话 tab groups requests first, followed by active conversations and
recent history. Tap the title to switch workspaces or the search icon to
find a conversation by title or workspace name. The tab badge counts
pending conversations across workspaces, excluding Super Agent.

The chat shows your messages, streaming replies, agent reports, notices and
errors. Reasoning, tool logs, intermediate tool narration and context updates
stay out of the conversation. The status and stop button sit above the composer.
Pending approvals, questions and device requests remain visible. Open an
approval to review the requested action and its arguments before deciding.
Use the copy icon on a reply to copy its original text, including Markdown.

Radar handoffs show the source account, post excerpt and photo count when
available. Tap the source link to open the original post or expand the card
to see the routing reason and complete handoff.

## Conversation models

Ask Super Agent to list the available models, dispatch work with a specific
provider/model, or switch an existing project conversation without sending
a message. Use the menu at the top of the conversation to see or change the model for the next turn.
A manual selection applies when you send and the conversation keeps that
model. Running and already queued turns keep their original models.

## Verification

Run from the repository root with Xcode and Swift installed.

```sh
(cd OllupiProtocol && swift test)
bash Tests/run.sh
```

The second command needs Go and a sibling ../ollupi checkout for the Go
module dependencies. It starts a temporary loopback WebSocket fixture on
port 49381. It uses synthetic credentials, checks the handshake headers
and text frames, and exercises thread operations, approvals, user input
and streamed replies without requiring a production account.

## Updating the protocol

```sh
cp ../ollupi/gateway/protocol.schema.json contract/
cd OllupiProtocol
swift run OllupiProtocolCodegen ../contract/protocol.schema.json Sources/OllupiProtocol/Generated/Generated.swift
```

Update Contract.protocolSHA256 with the digest printed by the generator.

## Simulator release

The [1.0.11 release](https://github.com/0xfakeSpike/ollupi-ios/releases/tag/v1.0.11)
includes a build for the arm64 iOS Simulator on Apple Silicon. Use Xcode
with an iOS 27 simulator and an [Ollupi v0.35.46 gateway](https://github.com/0xfakeSpike/ollupi/releases/tag/v0.35.46).
Unzip the archive, boot the simulator, and run the following in the extracted directory.

```sh
xcrun simctl install booted Ollupi.app
xcrun simctl launch booted ai.ollupi.ios
```

To build the simulator bundle from source, run `bash Ollupi/build-app-sim.sh`
with the iOS 27.2 SDK installed. Physical devices require a separate signed
build from Xcode.
