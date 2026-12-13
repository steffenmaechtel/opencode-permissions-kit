/** @jsxImportSource @opentui/solid */
// opencode permissions kit -- TUI mode display (docs/_archive/design/plan-ui-tui-opencode.md)
//
// Renders the kit's container-tools state in the app_bottom slot
// (append mode: own thin row, visible on home + session screens):
//
//   opencode-permissions-kit (0.0.21) Mode: with ddev/docker
//   opencode-permissions-kit (0.0.21) Mode: no ddev/docker
//
// Bypass case (the TUI does NOT run as the kit's opencode user — e.g.
// the original binary started as the developer): a loud warning row
// instead, in the theme's error color (the default user additionally
// carries the red opencode-danger theme):
//
//   WARNING UNSECURE (bypass of opencode-permissions-kit detected)
//
// The mode is derived live from the kit's install.conf on every render
// (backend toggles via `config.sh container-backend` show up without a
// restart), the version comes from the same file's VERSION= stamp
// (install.conf is the canonical kit stamp, 644 root:root — readable by
// the opencode user; LIBDIR carries no VERSION file). Bypass detection
// compares the process user (os.userInfo — the real uid, immune to env
// spoofing) against install.conf's OPENCODE_USER. Colors follow the
// user's own theme (theme.info / theme.textMuted / theme.error).
// Everything is defensive: a broken plugin must never take the TUI
// down.
//
// Deployed to /usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx,
// registered by /home/opencode/.config/opencode/tui.json AND the
// default user's ~/.config/opencode/tui.json (kit-managed). Validated
// as a bare plugin against opencode 1.18.15/1.18.21 — loads with zero
// npm installs (JSX runtime + type imports resolve against opencode's
// own bundle; @opentui/* are optional peers).
import fs from "node:fs"
import os from "node:os"
import type { TuiPlugin, TuiPluginModule } from "@opencode-ai/plugin/tui"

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

const tui: TuiPlugin = async (api) => {
  api.slots.register({
    order: 50,
    slots: {
      app_bottom() {
        try {
          const confPath = process.env.OPK_TUI_CONF ?? CONF
          const { mode, version, bypass } = kitState(confPath)
          // Optional chaining (#661 P5 parity with the 2x twin): an
          // undefined api.theme.current used to throw into the catch
          // below and render the bypass WARNING row as NOTHING — exactly
          // in the case the row exists for. A missing token now degrades
          // to an undefined fg (the same shape a key-missing theme
          // already produced). The runtime premise — the renderer
          // tolerates an undefined fg prop — is validated against the
          // 2.x renderer only (the 2x twin's comment, #675 a S2); for
          // the 1.x pipeline it is not provable in this repo, and if it
          // does not hold the row vanishes again (no worse than before
          // this change).
          const theme = api.theme.current
          if (bypass) {
            return (
              <box paddingLeft={2} paddingRight={2} paddingBottom={1} flexShrink={0}>
                <text fg={theme?.error}>{WARNING}</text>
              </box>
            )
          }
          const color = mode === "with ddev/docker" ? theme?.info : theme?.textMuted
          const prefix = version ? `opencode-permissions-kit (${version})` : "opencode-permissions-kit"
          return (
            <box paddingLeft={2} paddingRight={2} paddingBottom={1} flexShrink={0}>
              <text fg={color}>{prefix} Mode: {mode}</text>
            </box>
          )
        } catch {
          return undefined
        }
      },
    },
  })
}

const plugin: TuiPluginModule & { id: string } = {
  id: "opencode-permissions-kit-mode",
  tui,
}

export default plugin
