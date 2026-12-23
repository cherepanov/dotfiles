# fix(polkit): show fingerprint prompt and match errors

Repo: [pop-os/cosmic-osd](https://github.com/pop-os/cosmic-osd)
Branch: [`cherepanov/cosmic-osd:fingerprint-polkit`](https://github.com/cherepanov/cosmic-osd/tree/fingerprint-polkit) (`916c66b`)
Base: `master` at `c8d86ac`

Closes https://github.com/pop-os/cosmic-osd/issues/172

## Summary

The polkit dialog already gets PAM text and error messages during fingerprint auth. It stores them in `message` and never draws that field. The dialog looks password-only, and a failed scan is invisible.

This PR draws those PAM messages, leaves a failed match on screen when `pam_fprintd` immediately asks for another scan, and keeps the password field hidden until PAM asks for a password.

## What the dialog does today

`src/subscriptions/polkit_agent_helper.rs` maps `PAM_TEXT_INFO` to `Event::ShowDebug` and `PAM_ERROR_MSG` to `Event::ShowError`.

`src/components/polkit_dialog.rs` puts both into `message: Option<String>`, with the comment `// TODO show`. `view()` draws the static polkit action text and the password field. `self.message` is unused.

The capture on [#172](https://github.com/pop-os/cosmic-osd/issues/172) was taken with `pkttyagent` on the same action:

```text
Info:  Place your finger on the fingerprint reader
Error: Failed to match fingerprint
Info:  Place your finger on the fingerprint reader
```

`pam_fprintd` sends the next finger prompt right after the error. In that capture the error lasted 9 to 57 ms, so one shared field would flash the failure for less than a frame. The retry also arrives without a new polkit `Request`, so the error has to survive the next info message.

While the reader is armed, the dialog still shows an empty password field. Nothing on screen says a finger scan is what PAM wants.

## What this change does

Only `src/components/polkit_dialog.rs` changes.

PAM info and PAM errors now live in separate fields. While the reader is armed, the dialog shows the current info text. A failed match goes under that text in red and stays there when the next finger prompt arrives.

The error is cleared when PAM sends a new `Request`, which is the password prompt after fingerprint finishes, or when a failed conversation starts over.

`password_prompt` starts false and becomes true on `Event::Request`. Until then the password field is hidden and Authenticate is ignored. The finger message and the password field share one slot the height of the secure input, so the dialog keeps the same height when PAM switches from finger to password. A failed password retry still uses the existing red `invalid-password` line.

The password path keeps [#241](https://github.com/pop-os/cosmic-osd/pull/241): if PAM asks again in the same conversation after a wrong password, input comes back, the field is cleared, and the retry count goes up. A failed fingerprint conversation leaves that count alone, so the dialog does not say the password was invalid. The PAM error stays until the next password prompt or a new error. A new polkit dialog starts with the retry count at zero. Cancel-on-compositor-close from [#249](https://github.com/pop-os/cosmic-osd/pull/249) is still there.

## Behavior

| PAM moment | Dialog |
|------------|--------|
| Reader armed | Finger prompt text. Password field hidden. |
| Failed scan | Same finger prompt, plus the PAM error in red. |
| Fingerprint finished, password requested | Password field appears. Finger text and match error are cleared. |
| Wrong password, PAM asks again | Password field stays. Existing invalid-password handling still applies. |
| Conversation fails and restarts | Finger prompt again. |

Authenticate does nothing until PAM has asked for a password. That stops a stray submit from sending an empty password while the reader is waiting.

PAM still runs through the distribution polkit stack and `polkit-agent-helper-1`. If that stack runs `pam_fprintd` before `pam_unix`, the password field shows up when PAM reaches the password module. This PR starts one PAM conversation, same as today. Password typing waits until the fingerprint module has finished.

## Related issues and earlier work

| Link | Relation |
|------|----------|
| [cosmic-osd#172](https://github.com/pop-os/cosmic-osd/issues/172) | The open request this PR implements. The dialog gives no hint that a scan is available, and match failures never appear. The thread documents the dropped `PAM_TEXT_INFO` / `PAM_ERROR_MSG` path and the overwrite race. |
| [cosmic-osd#222](https://github.com/pop-os/cosmic-osd/pull/222) | Earlier fingerprint polkit PR, now closed. It also drew `PAM_TEXT_INFO` and split info from error, and it added a root helper that ran fingerprint and password stacks together. Notes on that PR found two dialog bugs: a match error left under the password field, and the finger prompt hidden while an error was showing. This PR keeps those two cases separate. The PR was closed because LLM-generated changes were no longer accepted. |
| [cosmic-greeter#480](https://github.com/pop-os/cosmic-greeter/pull/480) | Open greeter RFC for fingerprint unlock, including concurrent fingerprint and password stacks. Same auth problem on the lock screen. This PR only changes the polkit dialog. |
| [cosmic-greeter#173](https://github.com/pop-os/cosmic-greeter/issues/173) | Lock screen blocks password entry while fingerprint is waiting. Related UX, different surface. |
| [cosmic-greeter#354](https://github.com/pop-os/cosmic-greeter/issues/354) | Closed greeter request for fingerprint and password at the same time. |
| [cosmic-osd#241](https://github.com/pop-os/cosmic-osd/pull/241) | Merged. Re-enable polkit input when PAM prompts again. Kept in this PR. |
| [cosmic-osd#249](https://github.com/pop-os/cosmic-osd/pull/249) | Merged. Cancel the polkit request when the compositor closes the dialog. Kept in this PR. |
| [cosmic-osd#242](https://github.com/pop-os/cosmic-osd/pull/242) | Merged hang fix in the polkit agent dialog. Already on `master`. |
| [cosmic-osd#87](https://github.com/pop-os/cosmic-osd/issues/87) | Closed. Dialog stuck after a failed `pam-u2f` attempt. Different PAM module. |
| [cosmic-osd#197](https://github.com/pop-os/cosmic-osd/issues/197) | Open request to disable cosmic-osd's polkit agent. Outside this PR. |

## Left alone

Concurrent fingerprint and password PAM stacks, `/etc/pam.d/polkit-1`, a new helper, greeter fingerprint UI, and a Settings toggle for polkit. The polkit dialog stays always on.

## Test

`cargo test` on this branch builds `cosmic-osd`. There is no polkit dialog unit test in the crate.

On a session with `pam_fprintd` in the polkit stack, `pkexec true` should show the finger prompt, keep a failed match visible across the next scan, then show the password field if PAM falls through to password.
