---
name: talk-to-me
description: Say something out loud to the user with Talk to Me (local text-to-speech) by running `talktome speak`. Use it mid-task when the user should hear something now, such as being blocked on a question or a long task finishing a milestone, or when the user asks you to say something aloud. Your final reply is already read aloud.
allowed-tools: Bash(talktome speak:*), Bash(talktome voices), Bash(talktome stop)
---

# Talk to Me

Talk to Me reads text aloud on the user's Mac. Your final reply at the end of each turn is already read to the user automatically, so don't repeat it with this command.

Speak only when it helps the user to hear something before your turn ends:

- you are blocked and need their answer, a choice or an approval
- a long task reached a milestone they are waiting for, or failed
- they asked you to say something out loud

Keep it to one or two short sentences, written to be heard: no code, file paths or URLs.

## Commands

Say something (it waits its turn behind anything already playing):

```bash
talktome speak --app __APP__ "The migration finished. I need you to pick a port before I continue."
```

For text with quotes or several lines, pass it on stdin:

```bash
talktome speak --app __APP__ <<'EOF'
Tests pass. Two warnings are left; want me to fix them?
EOF
```

Options:

- `--interrupt`: stop what is playing and say this now. Only for something urgent.
- `--voice NAME`: a voice from `talktome voices`.

Other commands:

- `talktome voices`: the voices of the active model.
- `talktome stop`: stop speaking and clear the queue. Only when the user asks.

If `talktome` isn't found, use the full path: `__TALKTOME__`. If the command fails because the sandbox blocks the local connection (127.0.0.1), ask to run it outside the sandbox. If Talk to Me isn't running, tell the user in your reply instead of retrying.
