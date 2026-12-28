// Used in a personal copy of Herdr's Files panel. Capture the local path at
// render time so a later focus change cannot redirect a click to another repo.
import { openOverlay } from "herdr";

export function withReadMenu(row, root, on, entry, path) {
  if (on != null || entry.dir || !root?.startsWith("/") ||
      !/\.(md|markdown|txt|text|env)$|^\.env\./i.test(entry.name)) return row;
  const readPath = (root.endsWith("/") ? root : root + "/") + path;
  return row.on_mouse_down("right", (_e, cx) => {
    cx.stop_propagation();
    openOverlay({ mod: "talk-to-me", kind: "popup", width: 222, props: { readPath } });
  });
}
