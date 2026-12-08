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
  (defun my-eca-wrapper (command roots)
    "Wrapper function for ECA with bubblewrap."
    (let* ((workspace (if roots (car roots) (expand-file-name ".")))
           (cache (expand-file-name "~/.cache/eca"))
           (local-bin (expand-file-name "~/.local/bin"))
           (eca-bin-dir (expand-file-name "~/.config/emacs/eca"))
           (bwrap (or "/usr/bin/bwrap" "bwrap"))
           (eca-conf (expand-file-name "~/.config/eca"))
           ;; ~/.config/eca is a tree of symlinks into dot-files.
           (eca-conf-target (expand-file-name "~/dot-files/files/.config/eca"))
           (netrc (expand-file-name "~/.netrc"))
           (mise-conf (expand-file-name "~/.config/mise"))
           (agent-sock (getenv "SSH_AUTH_SOCK"))
           (bus-proxy (my-eca-dbus-proxy-socket))
           (bus-path (format "/run/user/%d/bus" (user-uid))))
      (append (list bwrap
                    "--ro-bind" eca-conf eca-conf
                    "--ro-bind" eca-conf-target eca-conf-target
                    "--ro-bind" netrc netrc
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
                    "--bind" workspace workspace
                    "--bind" cache cache
                    "--die-with-parent")
                command)))
  (setq eca-process-wrapper-function #'my-eca-wrapper))