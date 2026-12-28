// node --experimental-vm-modules --test tests/file_menus.mjs
// Exercise the host callbacks without opening any real files or starting speech.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { compileFunction, SourceTextModule, SyntheticModule } from "node:vm";
import { posix } from "node:path";

const source = (path) => readFileSync(new URL("../integrations/" + path, import.meta.url), "utf8");
const doc = "notes/What's new $(today).MD";
const root = "/project with spaces";
const absolute = root + "/" + doc;
const supported = ["notes.md", "Notes.MARKDOWN", "brief.txt", "a.text", ".env", ".env.local", "dev.ENV"];
const unsupported = ["mail.pdf", "my.envoy", "notes.txt.exe", "no-extension"];

function commonJS(path, host) {
  const module = { exports: {} };
  const run = compileFunction(source(path), ["module", "exports", "require"], { filename: path });
  run(module, module.exports, (name) => {
    assert.ok(name in host, "unexpected dependency " + name);
    return host[name];
  });
  return module.exports;
}

test("Explorer and tab menus use just the clicked local path as one argument", () => {
  const { commands, menus } = JSON.parse(source("vscode/extension/package.json")).contributes;
  for (const key of ["explorer/context", "editor/title/context"]) {
    const [item] = menus[key];
    assert.equal(item.command, commands[0].command);
    assert.match(item.when, /resourceScheme == file/);
    const pattern = new RegExp(item.when.split("/")[1], "i");
    for (const name of supported) assert.match(name, pattern);
    for (const name of unsupported) assert.doesNotMatch(name, pattern);
  }
  assert.match(menus["explorer/context"][0].when, /!explorerResourceIsFolder/);
  let read, call, error;
  const plugin = commonJS("vscode/extension/extension.js", {
    vscode: {
      commands: { registerCommand(id, fn) { assert.equal(id, commands[0].command); read = fn; } },
      window: { showErrorMessage(msg) { error = msg; } },
    },
    "node:child_process": { execFile(...args) { call = args; } },
    "node:os": { homedir: () => "/local" },
    "node:path": posix,
  });
  plugin.activate({ subscriptions: [] });
  read({ scheme: "vscode-remote", fsPath: absolute });
  read({ scheme: "file", authority: "remote", fsPath: absolute });
  assert.equal(call, undefined);
  read({ scheme: "file", fsPath: absolute }, [{ scheme: "file", fsPath: root + "/.env" }]);
  assert.deepEqual(call.slice(0, 2), ["/local/.local/bin/talktome", ["--file", absolute]]);
  call[3]({ code: 1 }, "", "file too large");
  assert.equal(error, "file too large");
});

test("Herdr only adds right-click on supported local files", async () => {
  let popup, click;
  const mod = new SourceTextModule(source("herdr/talk-to-me/file-row.js"));
  await mod.link(() => new SyntheticModule(["openOverlay"], function () {
    this.setExport("openOverlay", (spec) => { popup = spec; });
  }));
  await mod.evaluate();
  const row = { on_mouse_down(button, fn) { assert.equal(button, "right"); click = fn; return this; } };
  function build(path, dir = false, on = null) {
    click = null;
    mod.namespace.withReadMenu(row, root, on, { dir, name: posix.basename(path) }, path);
    return click;
  }
  for (const name of supported) assert.ok(build(name));
  for (const name of unsupported) assert.equal(build(name), null);
  assert.equal(build(doc, true), null);
  assert.equal(build(doc, false, "remote"), null);
  build(doc)(null, { stop_propagation() {} });
  assert.equal(popup.props.readPath, absolute);
  assert.equal(popup.mod, "talk-to-me");
});

test("Herdr provides a Files toggle when the workspace hides its own", async () => {
  const calls = [];
  const files = { id: "files", content: { mod: "talk-to-me-files" } };
  const body = { id: "panel-body", children: [files], active: "changes" };
  const panel = { id: "panel", hidden: true, children: [body] };
  const mod = new SourceTextModule(source("herdr/talk-to-me/main.js") + "\nexport { filesToggle };");
  await mod.link((name) => {
    const names = {
      "gpui-kit": ["View", "div"],
      "gpui-base": ["h_flex"],
      herdr: ["agents", "checking", "closeOverlay", "exec", "home", "layout", "notify", "props", "readTextFile", "run", "shared", "theme"],
    }[name];
    return new SyntheticModule(names, function () {
      if (name === "gpui-kit") this.setExport("View", class {});
      if (name === "herdr") this.setExport("run", (...args) => calls.push(args));
    });
  });
  await mod.evaluate();
  const toggle = () => mod.namespace.filesToggle({ children: [panel] });
  toggle()();
  panel.hidden = false;
  body.active = "files";
  toggle()();
  assert.deepEqual(calls, [
    ["layout.select", { stack: "panel-body", child: "files" }],
    ["layout.show", { id: "panel" }],
    ["layout.hide", { id: "panel" }],
  ]);
  files.content.mod = "custom";
  assert.equal(toggle(), undefined);
});

test("OpenCode reads the selected row only on explicit menu choice in a local workspace", async () => {
  let panel, choice, closed = 0, local = true;
  const menus = [], calls = [];
  const setup = commonJS("opencode/talk-to-me-files/gui/init.js", {
    "@opencode/plugin": { defineWindow: (fn) => fn },
    "@opencode/ui": { col: (_, children) => children[1], text() {}, fileTree: (spec) => spec },
  });
  setup({
    services: {
      Server: { IsLocal: () => local },
      Workspace: {
        Relative: (path, dir) => path.startsWith("/") ? posix.relative(dir, path) : path,
        OpenTree: (Root) => ({ Root, Close() { closed++; } }),
      },
      Menu: { async OpenAsync(spec) { menus.push(spec); return choice; } },
      Process: { async RunAsync(spec) { calls.push(spec); return { ok: true }; } },
      Toast: { Error: assert.fail },
    },
    AddPanel(spec) { panel = spec; },
    Disposing: { Connect() {} },
  });
  const props = { directory: root, sessionId: "s1" };
  const tree = panel.render({}, props);
  for (const path of [...unsupported, "../outside.md", "/etc/outside.txt"]) await tree.onContextMenu({ path });
  assert.equal(menus.length, 0);
  for (const path of supported) await tree.onContextMenu({ path });
  assert.equal(menus.length, supported.length);
  assert.equal(calls.length, 0);
  assert.deepEqual(menus[0].items.map((item) => item.id), ["read"]);
  choice = "read";
  await tree.onContextMenu({ path: absolute });
  assert.deepEqual(calls[0].args, ["--file", doc]);
  assert.equal(calls[0].cwd, root);
  local = false;
  await tree.onContextMenu({ path: doc });
  assert.equal(calls.length, 1);
  panel.onClose(props);
  assert.equal(closed, 1);
});
