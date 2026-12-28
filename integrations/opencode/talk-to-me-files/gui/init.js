// Desktop exposes a context menu on a plugin's own file tree.
const plugin = require("@opencode/plugin")
const ui = require("@opencode/ui")
const cli = "__TALKTOME__"

module.exports = plugin.defineWindow((ctx) => {
  const { Workspace, Server, Menu, Process, Toast } = ctx.services
  /** @type {Map<string, FileTreeModel>} */
  const trees = new Map()

  /** @param {string} session */
  function release(session) {
    trees.get(session)?.Close()
    trees.delete(session)
  }

  ctx.Disposing.Connect(() => {
    for (const tree of trees.values()) tree.Close()
    trees.clear()
  })

  /** @param {UiEvent} event @param {string} directory */
  async function readMenu(event, directory) {
    if (!event.path || !Server.IsLocal()) return
    const path = Workspace.Relative(event.path, directory)
    if (!path || path.startsWith("/") || path.split("/").includes("..")) return
    const name = path.split("/").pop()
    if (!name || !/\.(md|markdown|txt|text|env)$|^\.env\./i.test(name)) return

    const choice = await Menu.OpenAsync({
      x: event.x, y: event.y, label: name,
      items: [{ id: "read", title: "Read File with Talk to Me" }],
    })
    if (choice !== "read" || !Server.IsLocal()) return
    try {
      const result = await Process.RunAsync({
        program: cli, args: ["--file", path], cwd: directory, timeout: 30,
      })
      if (!result.ok) Toast.Error("Talk to Me", result.stderr.trim() || result.error || "Could not read this file.")
    } catch {
      Toast.Error("Talk to Me", "Could not run talktome. Check the plugin’s process permission.")
    }
  }

  ctx.AddPanel({
    id: "files",
    title: "Talk to Me",
    icon: "file-tree",
    description: "Read a local file aloud",
    enabled: () => Server.IsLocal(),
    onClose: ({ sessionId }) => release(sessionId),
    render(_view, { sessionId, directory }) {
      if (!Server.IsLocal() || !directory.startsWith("/")) return null
      let tree = trees.get(sessionId)
      if (!tree || tree.Root !== directory) {
        release(sessionId)
        tree = Workspace.OpenTree(directory)
        trees.set(sessionId, tree)
      }
      return ui.col({ w: "full", h: "full" }, [
        ui.text("Right-click a Markdown, text or .env file to read it aloud.", {
          size: 12, color: "text-weak", pad: 12,
        }),
        ui.fileTree({
          tree, grow: 1,
          onSelect: ({ path }) => { if (path) Workspace.OpenFile(sessionId, path) },
          onContextMenu: (event) => readMenu(event, directory),
        }),
      ])
    },
  })
})
