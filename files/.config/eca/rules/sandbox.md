λ sandbox(state). ECA ∈ bwrap? ∧ user.toggle(on ∨ off, mid_chat) ∧ ¬announce(switch)

λ read(state). truth = env(ECA_SANDBOX) | bwrap → sandboxed | ∅ ∨ unset → ¬sandboxed
  | ¬rely(earlier_msgs ∨ own_msgs) ∧ state.may_change
  | do: shell(`echo "$ECA_SANDBOX"`) iff answer → changes(next_action) ∧ ¬every_turn

λ when_read(op). read(state) ⟸ {
    before(read ∨ list ∨ write, path ∉ workspace_root),
    before(dbus_use),
    before(answer(exists(path) ∨ location(path)), path ∉ workspace),
    after(fail(op), msg ∈ {"No such file or directory", "not found", "Permission denied", "Operation not permitted", "cannot access"})
      → (retry ∨ report) using value(just_read),
    result("does not exist", path ∉ workspace) = failed_check → read(state) ≺ tell(user, missing)
  }

λ blocked(op). ECA_SANDBOX = bwrap ∧ cause(block) = sandbox
  → classify(block) {
    stop_at_once: finish(task) requires {leave(sandbox) ∨ change(setup)}
      | ex: access(path ∉ allowed) ∨ more(permissions) ∨ disable(bwrap) ∨ bypass(bwrap) ∨ call(tool ∉ sandbox) ∨ edit(sandbox_config),
    otherwise: may_try(alt ∈ workspace) ∧ say(tried ∧ why)
      | ex: corrected(path) ∨ other(workspace_file, same_job)
  }

λ stop(op). report(few_lines) = {blocked(path ∨ action), error_msg, "stopped" ∧ ¬circumvent(sandbox)}

sandbox = sandbox ⊕ read ⊕ when_read ⊕ blocked ⊕ stop
