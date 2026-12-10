;; -*- lexical-binding: t; -*-
(use-package eca
  :vc (:url "https://github.com/editor-code-assistant/eca-emacs" :rev :newest)

  :config
  (setq eca-chat-auto-add-cursor nil)
  (defvar my-eca-dbus-proxy nil "Running xdg-dbus-proxy process for the sandbox.")
  (defun my-eca-dbus-proxy-socket ()
    "Start (once) a filtered session-bus proxy and return its socket path.
Only org.freedesktop.Notifications is reachable through it."
    (let ((sock (expand-file-name "eca-dbus-proxy" (getenv "XDG_RUNTIME_DIR"))))
      (unless (process-live-p my-eca-dbus-proxy)
        (when (file-exists-p sock) (delete-file sock))
        (setq my-eca-dbus-proxy
              (make-process :name "eca-dbus-proxy"
                            :buffer " *eca-dbus-proxy*"
                            :noquery t
                            :command (list "xdg-dbus-proxy"
                                           (getenv "DBUS_SESSION_BUS_ADDRESS")
                                           sock
                                           "--filter"
                                           "--talk=org.freedesktop.Notifications")))
        (let ((tries 0))
          (while (and (< tries 20) (not (file-exists-p sock)))
            (sleep-for 0.1)
            (setq tries (1+ tries)))))
      (and (file-exists-p sock) sock)))
  (defvar my-eca-pending-roots nil
    "Folders of the session about to restart, bound by the next sandbox launch.
`eca-restart' starts the server with the session's initial folders and adds
the rest afterwards, so the wrapper would not see them in ROOTS.")
  (defun my-eca-sandboxed-p (session)
    "Non-nil if SESSION's server process was launched inside bubblewrap."
    (let ((proc (and session (eca--session-process session))))
      (and (processp proc)
           (equal (car (process-command proc)) "/usr/bin/bwrap"))))
  (defun my-eca-wrapper (command roots)
    "Wrapper function for ECA with bubblewrap."
    (let* ((workspaces (seq-filter #'file-directory-p
                                   (delete-dups
                                    (mapcar #'expand-file-name
                                            (append roots my-eca-pending-roots)))))
           (_ (setq my-eca-pending-roots nil))
           (cache (expand-file-name "~/.cache/eca"))
           (local-bin (expand-file-name "~/.local/bin"))
           (eca-bin-dir (expand-file-name "~/.config/emacs/eca"))
           (bwrap (or "/usr/bin/bwrap" "bwrap"))
           (eca-conf (expand-file-name "~/.config/eca"))
           ;; ~/.config/eca is a tree of symlinks into dot-files.
           (eca-conf-target (expand-file-name "~/dot-files/files/.config/eca"))
           (netrc (expand-file-name "~/.netrc"))
           ;; ~/.gitconfig is a symlink into dot-files; bwrap binds its target.
           (gitconfig (expand-file-name "~/.gitconfig"))
           (mise-conf (expand-file-name "~/.config/mise"))
           (agent-sock (getenv "SSH_AUTH_SOCK"))
           (bus-proxy (my-eca-dbus-proxy-socket))
           (bus-path (format "/run/user/%d/bus" (user-uid))))
      (append (list bwrap
                    "--ro-bind" eca-conf eca-conf
                    "--ro-bind" eca-conf-target eca-conf-target
                    "--ro-bind" netrc netrc
                    "--ro-bind" gitconfig gitconfig
                    "--ro-bind" mise-conf mise-conf)
              (mapcan (lambda (d) (let ((p (expand-file-name d))) (list "--bind" p p)))
                      '("~/.local/share/mise" "~/.local/state/mise" "~/.cache/mise"))
              (when (and agent-sock (file-exists-p agent-sock))
                (list "--bind" agent-sock agent-sock))
              (when bus-proxy
                (list "--bind" bus-proxy bus-path
                      "--setenv" "DBUS_SESSION_BUS_ADDRESS"
                      (concat "unix:path=" bus-path)))
              (list
                    "--ro-bind" "/usr/bin" "/usr/bin"
                    "--ro-bind" "/usr/local/bin" "/usr/local/bin"
                    "--ro-bind" "/bin" "/bin"
                    "--ro-bind" "/sbin" "/sbin"
                    "--ro-bind" "/lib" "/lib"
                    "--ro-bind" "/lib64" "/lib64"
                    "--ro-bind" "/usr/lib" "/usr/lib"
                    "--ro-bind" "/usr/lib64" "/usr/lib64"
                    "--ro-bind" "/etc" "/etc"
                    "--ro-bind" local-bin local-bin
                    "--ro-bind" eca-bin-dir eca-bin-dir
                    "--dev-bind" "/dev" "/dev"
                    "--ro-bind" "/proc" "/proc"
                    "--ro-bind" "/run/systemd/resolve" "/run/systemd/resolve"
                    "--tmpfs" "/tmp"
                    "--bind" cache cache)
              (mapcan (lambda (w) (list "--bind" w w)) workspaces)
              (list "--setenv" "ECA_SANDBOX" "bwrap"
                    "--die-with-parent")
              command)))
  (defun my-eca-remember-folders (&rest _)
    "Pass all of the session's folders to the next sandbox launch."
    (setq my-eca-pending-roots
          (when-let* ((s (eca-session)))
            (eca--session-workspace-folders s))))
  (advice-add 'eca-restart :before #'my-eca-remember-folders)
  (defun my-eca-lock-icon (orig session)
    "Prefix the chat mode line with SESSION's own sandbox state."
    (concat (if (my-eca-sandboxed-p session)
                (propertize "🔒 " 'help-echo "ECA runs in bubblewrap")
              (propertize "🙏 " 'help-echo "ECA runs without a sandbox"))
            (funcall orig session)))
  (advice-add 'eca-chat--mode-line-string :around #'my-eca-lock-icon)
  (defun my-eca-add-root (orig)
    "A sandboxed session cannot see a folder added after launch, so
restart it with the folder among its bound roots."
    (let ((session (eca-session)))
      (if (not (my-eca-sandboxed-p session))
          (funcall orig)
        (eca--session-add-workspace-folder
         session (read-directory-name "Add workspace: "))
        (eca-restart))))
  (advice-add 'eca-chat-add-workspace-root :around #'my-eca-add-root)
  ;; A closed chat buffer keeps `eca-chat--sync-last-buffer' on its
  ;; `post-command-hook'.  Restarting from the chat buffer made it hand itself
  ;; to the new session as its last chat buffer, so `eca-chat-open' reused it
  ;; instead of creating one.
  (defun my-eca-unhook-closed-chats (session &rest _)
    "Detach SESSION's closed chat buffers from the new session's tracking."
    (dolist (chat (eca--session-chats session))
      (when (buffer-live-p (cdr chat))
        (with-current-buffer (cdr chat)
          (remove-hook 'post-command-hook #'eca-chat--sync-last-buffer t)))))
  (advice-add 'eca-chat-exit :after #'my-eca-unhook-closed-chats)
  (defun eca-my-bwrap-on ()
    "Run the ECA server inside bubblewrap, restarting it if running."
    (interactive)
    (setq eca-process-wrapper-function #'my-eca-wrapper)
    (eca-restart)
    (message "ECA bubblewrap: on"))
  (defun eca-my-bwrap-off ()
    "Run the ECA server without a sandbox, restarting it if running."
    (interactive)
    (setq eca-process-wrapper-function nil)
    (eca-restart)
    (message "ECA bubblewrap: off"))
  (setq eca-process-wrapper-function #'my-eca-wrapper))