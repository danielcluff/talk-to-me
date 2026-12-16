// Talk to Me for OpenCode (v2): speaks the assistant's reply when a session
// finishes a turn. Installed by `talktome install opencode` into
// ~/.config/opencode/plugins/, which replaces __TALKTOME__ with the CLI path.
//
// V2 emits `session.execution.succeeded` when a turn is done; `session.idle`
// is kept for servers that emit it too, deduplicated by the assistant message.
// Sub-agent sessions (they have a parentID) are skipped so only the reply you
// see is read. The plugin loads once per location on a shared server, so each
// instance only handles sessions in its own location.

import { Plugin } from "@opencode/plugin"

const TALKTOME = "__TALKTOME__"

export default Plugin.define({
  id: "talk-to-me",
  async setup(ctx) {
    const controller = new AbortController()
    const lastSpoken = new Map<string, string>()

    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({
          types: ["session.execution.succeeded", "session.idle"],
          signal: controller.signal,
        })) {
          const id: string | undefined = event.data?.sessionID
          if (!id) continue
          try {
            const session = await ctx.session.get({ sessionID: id })
            if (!session || session.parentID) continue

            const myLoc = ctx.location?.directory
            const sessLoc = session.location?.directory
            if (myLoc && sessLoc && myLoc !== sessLoc) continue

            const messages = await ctx.session.context({ sessionID: id })
            const last = [...messages].reverse().find((m: any) => m?.type === "assistant")
            if (!last) continue
            const key = String((last as any).id ?? "")
            if (key && lastSpoken.get(id) === key) continue

            const text = ((last as any).content ?? [])
              .filter((p: any) => p?.type === "text" && typeof p.text === "string")
              .map((p: any) => p.text)
              .join("\n\n")
              .trim()
            if (!text) continue

            if (key) lastSpoken.set(id, key)
            const cwd: string = sessLoc ?? myLoc ?? ""
            const payload = JSON.stringify({ session_id: id, cwd, text })
            const proc = Bun.spawn([TALKTOME, "hook", "opencode"], {
              stdin: new Blob([payload]),
              stdout: "ignore",
              stderr: "ignore",
            })
            proc.unref()
          } catch {
            // never disturb the session
          }
        }
      } catch {
        // subscription aborted on unload
      }
    })()

    return () => controller.abort()
  },
})
