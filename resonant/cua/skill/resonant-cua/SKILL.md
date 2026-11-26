---
name: resonant-cua
description: Operate macOS apps through Resonant's computer-use tools. Use only when the user directly asks you to look at, click, type into or otherwise control something on their desktop, outside a terminal or a file.
---

# Resonant computer use

Resonant gives you a helper that can see windows and drive native apps on the user's Mac. It is a shared, real desktop. Treat each action as something the user will watch happen.

## Consent comes first

The tools being attached is not a request to use them. Start only when the user's message asks for work on a desktop app, a window or the screen. If a task can be finished with files, a shell or an API, do that instead.

Stop and ask before any step that:

- sends, posts, buys, deletes or publishes something;
- touches a password manager, a banking page, or a system settings pane;
- reads the clipboard or captures the whole display, when the task did not need it.

A permission prompt from macOS belongs to the user. Report it and wait. Never try to click through it.

## Work in a loop

1. Call `check_permissions` once. If Accessibility or Screen Recording is missing, tell the user which one and stop.
2. Find the target with `list_apps` or `list_windows`. Launch with `launch_app`, which keeps the app in the background.
3. Read it with `get_window_state`. It returns the accessibility tree and a screenshot. Prefer element tokens from the tree over screen coordinates.
4. Act with the smallest tool that fits: `click`, `type_text`, `press_key`, `hotkey`, `scroll`, `set_value`, `invoke_menu`. Batch related steps in `run_steps`.
5. Read the window again and compare it with what you expected. A call that returned without error has not shown that the app changed.

Coordinates are pixels in the window screenshot, not screen points. Tokens expire when the window changes, so fetch fresh state after anything that reloads the view.

## Stay out of the way

- Keep apps in the background. Call `bring_to_front` only when a step cannot work otherwise, and say why.
- Do not move, resize or close windows the task does not name.
- Use `agent_display` to work on a virtual display when the user is busy on their own screen.
- Use the browser tools for a page you can reach by URL, and the desktop tools for everything else.

## Finish cleanly

Call `end_session` when the task is done. Tell the user what you did and which windows you touched. If something went wrong halfway, say what state you left the app in.
