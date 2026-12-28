// Run with "claude plugin test integrations/claude-code". All processes are stubs.
import { expect, test } from "claude-code/testing";

const menu = {
  component: "ContextMenu", surface: "desktop", requestId: "menu:1", plugin: "talk-to-me",
} as const;

test("only a click reads a local file and keeps the path in one argument", async ($, on) => {
  const calls: string[][] = [];
  on("process.run", (_, e) => {
    calls.push([...e.argv]);
    return { value: { exitCode: 0, stdout: "", stderr: "", isStdoutTruncated: false, isStderrTruncated: false } };
  });
  const entries = [
    [{ link: { href: "file:///work/notes%20v1.md#L42" } }, "/work/notes v1.md"],
    [{ code: { text: "docs/what's new $(today).txt:20:3", isBlock: false } }, "docs/what's new $(today).txt"],
    [{ selection: { text: ".env.local" } }, ".env.local"],
  ] as const;
  for (const [props, path] of entries) {
    const ui = await $.ui.mount({ ...menu, props });
    expect(calls).toHaveLength(0);
    await ui.press({ key: "read-file" });
    expect(calls.pop()).toEqual(["__TALKTOME__", "--file", path]);
    await ui.unmount();
  }
});

test("no file action on web links, remote URLs, invalid paths or code blocks", async ($) => {
  for (const props of [
    { link: { href: "https://example.org/doc.txt", text: "local.md" } },
    { link: { href: "file://remote/path/test.env" } },
    { link: { href: "file:///tmp/bad%00name.md" } },
    { code: { text: "cat README.md", isBlock: true } },
    { selection: { text: "first.md\nsecond.md" } },
    { selection: { text: "manual.pdf" } },
    {},
  ]) {
    const ui = await $.ui.mount({ ...menu, props });
    expect(await ui.find({ key: "read-file" })).toBeUndefined();
    await ui.unmount();
  }
});

test("the command passes a saved relative path without putting text into the reply", async ($, on) => {
  let args;
  on("process.run", (_, e) => {
    args = e.argv;
    return { value: { exitCode: 0, stdout: "private output", stderr: "", isStdoutTruncated: false, isStderrTruncated: false } };
  });
  const result = await $.command.run({ command: "read-file", args: "docs/A file.md" });
  expect(args).toEqual(["__TALKTOME__", "--file", "docs/A file.md"]);
  expect(result.text).toBeUndefined();
  expect(result.context).toBeUndefined();
});
