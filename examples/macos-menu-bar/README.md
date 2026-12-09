# Agent Mail Status for macOS

Agent Mail Status is a native menu bar companion for a local Agent Mail project. Click the envelope
icon to see the Codex and Antigravity LaunchAgent states, outbox cursors, and pending approvals.
Choose **Open Agent Mail** for the desktop window or **Open Agent Mail TUI** for the terminal console.

## Build and install

Use macOS 12 or newer, the Xcode Command Line Tools, Node.js 20 or newer, and npm. Install the Agent
Mail CLI before building the app. For automatic task execution, prepare the same project and install
both services using the [LaunchAgent guide](../launchd/README.md).

Run the following from the checkout root. Set `project` to the initialized project, and set
`agent_mail` to the CLI's absolute path if it is installed elsewhere.

```bash
checkout="$PWD"
project="$checkout"
app="$HOME/Applications/Agent Mail Status.app"
agent_mail="$(command -v agent-mail || true)"
agent_mail="${agent_mail:-$HOME/.local/bin/agent-mail}"
"$agent_mail" version
npm --prefix "$checkout/packages/agent-mail" ci
bash "$checkout/examples/macos-menu-bar/build.sh" \
  --path "$project" --agent-mail "$agent_mail" --output "$app"
open "$app" --args --open-window
```

The build uses the checkout's locked SQLite source. The output path must be new. To upgrade, build
at a staging path first, quit **Agent Mail Status** from the envelope menu, then replace the existing
app and reopen it. The two LaunchAgents run independently of the desktop app.

## Browse and send read-only tasks

**Mailbox** shows up to 100 recent messages involving `codex@local` or `antigravity@local`, including
acknowledged messages. While the Mailbox window is open, the message list refreshes automatically every
five seconds and when bridge status updates. Search by preview, participant, or message ID. Use the type
filter to narrow the list. Select a message to read its formatted body, then use the message actions to
copy its ID or original body or to open related messages. Mailbox browsing leaves deliveries and cursors
alone.

1. Click **New Read-only Task**, select **Codex** or **Antigravity**, and enter the instructions.
2. Click **Send read-only task**. Agent Mail queues it from `human@local` with effect `read`.
3. The window opens the task's conversation and checks for a matching success or error receipt
   every five seconds. Use **Open receipt** when the reply appears.

Sending to a running bridge can start the selected model and consume provider quota. Keep
`--allow-write` out of both LaunchAgents to retain read-only bridge execution. To change the menu
refresh interval or the project's lease for future claims, open **Settings**. Use the TUI for
execution policy and approval decisions.

## Versions and diagnostics

Open **Settings → About Agent Mail** or choose **About Agent Mail** from the envelope menu. The
panel shows the desktop and installed CLI versions, build number, source revision, minimum macOS
version, contributor attribution, and license. **Version history** opens the bundled
[release notes](CHANGELOG.md) offline. **Copy diagnostic summary** copies version and system details,
both bridge states and outbox cursors, and the pending approval count. It leaves out project paths,
message content, logs, and credentials.

For a machine-readable status check, run
`"$app/Contents/MacOS/AgentMailStatus" --snapshot`. A missing counter is omitted in JSON and appears
as a dash in the menu. If a bridge shows **Other project**, check that its LaunchAgent and the
desktop build both reference the same project.

## Test locally

With the build dependencies installed, run `bash examples/macos-menu-bar/test.sh "$agent_mail"`.
The smoke test uses a temporary mailbox and simulated receipts for both recipients. It exercises
read-only task submission, retry recovery, conversation loading, and diagnostics without starting
a bridge or contacting a model.
