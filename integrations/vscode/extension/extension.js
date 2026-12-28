const vscode = require("vscode");
const { execFile } = require("node:child_process");
const { homedir } = require("node:os");
const path = require("node:path");

exports.activate = (context) => {
  const cli = path.join(homedir(), ".local", "bin", "talktome");
  context.subscriptions.push(vscode.commands.registerCommand("talktome.readFile", (uri) => {
    // Use the resource from the menu, even when a different tab has focus.
    if (uri?.scheme !== "file" || uri.authority || !path.isAbsolute(uri.fsPath)) return;
    execFile(cli, ["--file", uri.fsPath], { timeout: 30000 }, (error, _, stderr) => {
      if (!error) return;
      const message = error.code === "ENOENT"
        ? "In Talk to Me, open Settings → General and install the talktome command."
        : stderr.trim() || "Talk to Me couldn’t read this file.";
      vscode.window.showErrorMessage(message);
    });
  }));
};
