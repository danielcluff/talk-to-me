// Claude Code sends a transcript link, inline code or selection to this menu.
// Pass just the path to the CLI, never the contents to the conversation.
const cli = "__TALKTOME__";

function localPath(value) {
  if (!value || /[\x00-\x1f\x7f]/.test(value)) return;
  let path = value.trim();
  if (/^file:\/\//i.test(path)) {
    try {
      const url = new URL(path);
      if (url.host || url.search) return;
      path = decodeURIComponent(url.pathname);
    } catch { return; }
  }
  if (/^(?:[a-z][\w+.-]*:|\/\/|~)|[\x00-\x1f\x7f\\]/i.test(path)) return;
  path = path.replace(/(?:#L\d+(?:-L?\d+)?|:\d+(?::\d+)?)$/, "");
  const name = path.split("/").pop();
  if (/\.(md|markdown|txt|text|env)$|^\.env\./i.test(name)) return path;
}

async function play($, path) {
  try {
    const result = await $.process.run([cli, "--file", path]);
    if (result.exitCode !== 0) $.ui.toast(result.stderr.trim() || "Talk to Me couldn’t read this file.");
  } catch {
    $.ui.toast("Couldn’t start Talk to Me. Check its installation on this Mac.");
  }
}

export function register(on) {
  on("ui.render", { component: "ContextMenu" }, ($, e, next) => {
    const { link, code, selection } = e.props;
    // Never treat the visible title of a web link as a local path.
    const path = localPath(link?.href ?? selection?.text ?? (code?.isBlock ? null : code?.text));
    if (!path) return next(e);
    const { Button } = $.ui.resolve(e);
    const name = path.split("/").pop();
    return Button({
      key: "read-file",
      label: /\.env$|^\.env\./i.test(name) ? "Read " + name + " aloud with Talk to Me (includes values)" : "Read File with Talk to Me",
      onPress: () => play($, path),
    });
  });

  on("session.start", async ($, e, next) => {
    if (e.isInteractive) await $.command.register({ name: "read-file", description: "Read a saved local file aloud with Talk to Me" });
    return next(e);
  });
  on("command.run", { command: "read-file" }, async ($, e) => {
    const path = localPath(e.args);
    if (!path) return { text: "Use /read-file followed by a Markdown, text or .env path.", isTextDisplayOnly: true };
    await play($, path);
    return {};
  });
}
