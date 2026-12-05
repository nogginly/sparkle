# Friction log

Tags as in [bench/savina/NOTES.md](../../bench/savina/NOTES.md).

| Tag | What happened | Done |
|---|---|---|
| `bug` | ponyc crashed (`ast_id: Assertion 'ast != NULL' failed`) on an actor with a field `@listener` and the method `_listener` that `TCPListenerActor` requires: both were `_listener` in Pony. A two-line class reproduces it. ponyc should report the clash; Sparkle made it. | Fixed in `tcp-echo-spike`: a field whose Pony name is a method's is primed, `_listener'`, as locals already are. A trait's methods that the type does not write out are not seen, so a clash with one of those is still possible. |
| `feature` | `net` will not compile without an SSL version, "You must select an SSL version to use", though the program uses no SSL, and Sparkle had no way to pass `ponyc -D`. | Built: `-D NAME` on `translate`, `check`, `build` and `run`, as `crystal build -D` and `ponyc -D`. Decided, built in `tcp-friction`: Sparkle chooses the flag from the libssl it finds, so plain TCP needs none; `-D` overrides. |
| `error` | A missing trait method is reported as "no body found for method '_on_start_failure'", pointing at the `include`. Writing it needs its signature, found only by reading the Pony source. | Decided, built in `tcp-friction`: the error names the signature in Sparkle's form, "write `def ref _on_start_failure(reason : StartFailureReason)`". |
| `crystal` | Pony's `net` is learnt from Pony's documentation: its callbacks, `TCPListenAuth.new(env.root)`, the `none` placeholders, `KeepReading`. A Crystal programmer has no other guide. | Decided, built in `tcp-friction`: [skills/sparkle/reference/networking.md](../../skills/sparkle/reference/networking.md). |
| — | The first three runs of the finished program hung, with no output, under `timeout`. Ten later runs, to a file, a terminal and a pipe, all ended correctly; the hang was not reproduced. | Watch for it in CI. |
| — | Constrained types: no place in this program wanted one. Ports are `String`s in Pony's API, and the data are bytes. | Evidence for the decision, as agreed. |
