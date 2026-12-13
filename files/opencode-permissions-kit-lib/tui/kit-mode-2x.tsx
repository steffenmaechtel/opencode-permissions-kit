/** @jsxImportSource @opentui/solid */
// opencode permissions kit -- TUI mode display, opencode 2.x CLI plugin
// (internal/records/opencode-2x.md; the v1 counterpart is kit-mode.tsx)
//
// Renders the kit's container-tools state inline in the built-in footer
// rows (home screen and session prompt):
//
//   opencode-permissions-kit (0.0.34) Mode: with ddev/docker
//   opencode-permissions-kit (0.0.34) Mode: no ddev/docker
//
// Bypass case (the TUI does NOT run as the kit's opencode user — e.g.
// the original binary started as the developer): a loud warning instead,
// in the theme's error color:
//
//   WARNING UNSECURE (bypass of opencode-permissions-kit detected)
//
// Same contract as the v1 plugin: the mode is derived live from the
// kit's install.conf on every render (backend toggles via `config.sh
// container-backend` show up without a restart), the version comes from
// the same file's VERSION= stamp (644 root:root, readable by everyone),
// and bypass detection compares the process user (os.userInfo — the
// real uid, immune to env spoofing) against install.conf's OPENCODE_USER.
// Colors follow the user's own theme tokens (text.subdued /
// text.feedback.info.default / text.feedback.error.default), read
// through optional chaining (#661 P5): a theme lacking the nested token
// paths used to throw into render()'s catch and render the WARNING row
// as NOTHING — exactly in the bypass case the row exists for. A missing
// token now degrades to the default color (fg undefined), the row still
// renders — the runtime premise (the renderer tolerates an undefined
// fg prop) is the shape validated against opencode 2.0.6, not provable
// in this repo (#675 a S2). Everything is defensive: a broken plugin
// must never take the TUI down.
//
// Deployed to /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx.
// REGISTRATION on 2.x is the plugins/<name>/ directory symlink
// (sh/tui-plugin.sh: mkdir -p plugins/opencode-permissions-kit +
// ln -sfn .../kit-mode-2x.tsx .../tui.tsx, issue #80 dir discovery) —
// cli.json `plugins` file-path entries are deliberately skipped by
// opencode's reconciliation (install-core.sh: "registering there does
// nothing"); py/tui-register.py's shipped role is UNREGISTER-only
// legacy cleanup of such inert entries, on both majors (#568 a P1).
// The v1 plugin API does not run on 2.x
// ("moving a file is not enough" — opencode 2 migration guide), hence
// this port; `import { Plugin } from "@opencode/plugin/tui"` resolves
// against opencode's own bundle at runtime, and absolute package paths
// are supported plugin sources, so this loads as a bare file with zero
// npm installs. Validated against opencode 2.0.6.
import fs from "node:fs"
import os from "node:os"
import { Plugin } from "@opencode/plugin/tui"

const CONF = "/etc/opencode-permissions-kit/install.conf"

const WARNING = "WARNING UNSECURE (bypass of opencode-permissions-kit detected)"

// OPK_TUI_CONF allows tests to point the parser at a fixture conf.
function kitState(confPath: string) {
  let backend = ""
  let version = ""
  let opencodeUser = ""
  try {
    const conf = fs.readFileSync(confPath, "utf8")
    // Quote-strip (issue #786): a hand-quoted conf value reads back the
    // same as the unquoted one, so mode/version/bypass facts stay correct.
    const val = (re: RegExp) => re.exec(conf)?.[1]?.trim()?.replace(/^['"]|['"]$/g, "") ?? ""
    backend = val(/^CONTAINER_BACKEND=(.+)$/m)
    // Charset scrub on the RENDERED value (#964 W13; unified onto the
    // bin/opk #842 per-value doctrine — pr-01059 a a9: every sh surface
    // '?'-replaces VERSION bytes outside A-Za-z0-9_.-. Glyph counts
    // agree for single-byte inputs; a multibyte char scrubs to one '?'
    // here (code-unit-wise) where the byte-wise tr renders one per
    // byte (pr-01059 b b1). backend/opencodeUser stay raw — compare
    // operands, never rendered.
    version = val(/^VERSION=(.+)$/m).replace(/[^A-Za-z0-9_.-]/g, "?")
    opencodeUser = val(/^OPENCODE_USER=(.+)$/m)
  } catch {
    // unreadable/missing install.conf: no kit facts, treat as no-backend
  }
  let bypass = false
  try {
    if (opencodeUser) bypass = os.userInfo().username !== opencodeUser
  } catch {
    // userInfo failing: assume the normal (non-bypass) case
  }
  const mode = backend === "docker-rootless" || backend === "podman-rootless" ? "with ddev/docker" : "no ddev/docker"
  return { mode, version, bypass }
}

export default Plugin.define({
  id: "opencode-permissions-kit-mode",
  setup(context) {
    const render = () => {
      try {
        const confPath = process.env.OPK_TUI_CONF ?? CONF
        const { mode, version, bypass } = kitState(confPath)
        const theme = context.theme
        if (bypass) {
          return (
            <box paddingLeft={2}>
              <text fg={theme?.text?.feedback?.error?.default}>{WARNING}</text>
            </box>
          )
        }
        const color =
          mode === "with ddev/docker" ? theme?.text?.feedback?.info?.default : theme?.text?.subdued
        const prefix = version ? `opencode-permissions-kit (${version})` : "opencode-permissions-kit"
        return (
          <box paddingLeft={2}>
            <text fg={color}>
              {prefix} Mode: {mode}
            </text>
          </box>
        )
      } catch {
        return <text></text>
      }
    }
    // One full-width own row per screen (v1 parity, wraps gracefully on
    // narrow terminals). Home: appending to the home footer adds a line to
    // the footer area. Sessions: the prompt footer is a ROW container —
    // append/after siblings stay in its horizontal flow (squeezed into a
    // wrapping right segment at narrow widths) — so the session row comes
    // from the app slot instead, gated on the reactive route; it renders
    // below the whole prompt area as its own line. Plugin routes show no
    // kit row (v1 showed home + session screens only).
    context.ui.slot({ append: "home.footer", render })
    context.ui.slot({
      append: "app",
      render: () => {
        try {
          const route = context.ui.router.current()
          // paddingBottom: the app slot hugs the terminal's bottom edge —
          // one blank line below matches the air the home footer row has
          // (v1 carried paddingBottom={1} for the same reason).
          return route?.type === "session" ? <box paddingBottom={1}>{render()}</box> : <text></text>
        } catch {
          return <text></text>
        }
      },
    })
  },
})
