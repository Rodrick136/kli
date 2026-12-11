;;; Guix package definitions for kli, a coding agent that runs in a live SBCL
;;; image.  Build with:
;;;
;;;   guix build -L /path/to/this/directory kli
;;;
;;; Upstream builds with Nix (flake.nix/build.nix).  This follows its plain
;;; SBCL path instead (kli.asd plus build.lisp): load "kli", bake the boot
;;; snapshot, and dump an executable image with save-lisp-and-die.  The Nix
;;; relocation seam is skipped because store paths never move.

(define-module (kli)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix build-system asdf)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages lisp-check)
  #:use-module (gnu packages lisp-xyz))

(define-public sbcl-paren-repair
  ;; Lives in kleisli-io/cl-deps, which ships Nix expressions and no .asd.
  ;; This is the revision pinned by kli's flake.lock.
  (let ((commit "388fe8c6972d627d3101267b30608044908adadf")
        (revision "0"))
    (package
      (name "sbcl-paren-repair")
      (version (git-version "0.0.0" revision commit))
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/kleisli-io/cl-deps")
               (commit commit)))
         (file-name (git-file-name "cl-paren-repair" version))
         (sha256
          (base32 "0z0srg0nyz86v7kdbwba0i4vdbbx9rlg2xxdn1qz4p1apxfksiqj"))))
      (build-system asdf-build-system/sbcl)
      (arguments
       (list
        #:asd-systems ''("paren-repair")
        #:phases
        #~(modify-phases %standard-phases
            (add-after 'unpack 'extract-paren-repair
              ;; Keep only the paren-repair library, at the top level.
              (lambda _
                (let ((dir "libs/first-party/paren-repair"))
                  (for-each (lambda (file)
                              (rename-file (string-append dir "/" file) file))
                            '("package.lisp" "lexer.lisp" "judge.lisp"
                              "parse.lisp" "parse-faithful.lisp" "flatten.lisp"
                              "repair.lisp" "indent.lisp" "cst.lisp" "t")))
                (for-each delete-file-recursively
                          '("libs" "buildLisp" "patches" "default.nix"
                            "flake.nix" "flake.lock" "README.md"))))
            (add-after 'extract-paren-repair 'write-asd
              ;; Component order mirrors libs/first-party/paren-repair/default.nix.
              (lambda _
                (call-with-output-file "paren-repair.asd"
                  (lambda (port)
                    (display "\
(defsystem \"paren-repair\"
  :description \"Parens-only parinfer indent-mode delimiter repair.\"
  :license \"MIT\"
  :serial t
  :components ((:file \"package\") (:file \"lexer\") (:file \"judge\")
               (:file \"parse\") (:file \"parse-faithful\") (:file \"flatten\")
               (:file \"repair\") (:file \"indent\") (:file \"cst\"))
  :in-order-to ((test-op (test-op \"paren-repair/tests\"))))

(defsystem \"paren-repair/tests\"
  :depends-on (\"paren-repair\" \"fiveam\")
  :pathname \"t/\"
  :serial t
  :components ((:file \"package\") (:file \"test-engine\")
               (:file \"test-faithful\") (:file \"test-cst\")
               (:file \"test-indent\"))
  :perform (test-op (o c)
             (unless (uiop:symbol-call :fiveam :run!
                                       (uiop:find-symbol* :all :paren-repair-tests))
               (error \"paren-repair tests failed\"))))
" port))))))))
      (native-inputs (list sbcl-fiveam))
      (home-page "https://github.com/kleisli-io/cl-deps")
      (synopsis "Parinfer-style delimiter repair for Common Lisp source")
      (description
       "paren-repair balances parentheses in Common Lisp source using the
parinfer indent-mode rules, and provides a faithful concrete syntax tree for
source-form editing.  It is part of the kli coding agent.")
      (license license:expat))))

(define-public kli
  (package
    (name "kli")
    (version "0.2.2")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/kleisli-io/kli")
             (commit (string-append "v" version))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "1xhz7rh63wi6w3j9hj7106csrgvmg58846pvxzxv60y0q4pzvin3"))))
    (build-system asdf-build-system/sbcl)
    (arguments
     (list
      #:asd-systems ''("kli")
      ;; kli.asd defines no test system; upstream runs its suite through Nix.
      #:tests? #f
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'unpack 'use-gnu-store
            ;; Treat a /gnu/store image like a Nix store image: `kli update'
            ;; refuses to overwrite it and `kli version' shows the store hash.
            (lambda _
              (substitute* '("src/extensions/app/update.lisp"
                             "src/extensions/app/version.lisp")
                (("\"/nix/store/\"") "\"/gnu/store/\""))))
          (add-after 'create-asdf-configuration 'build-program
            (lambda _
              (let* ((data (string-append #$output "/share/kli"))
                     (image (string-append #$output "/bin/kli")))
                (copy-recursively "src/extensions/tui/style/themes"
                                  (string-append data "/kli/tui/style"))
                (copy-recursively "src/extensions/skills/builtin"
                                  (string-append data "/kli/skills"))
                (mkdir-p (dirname image))
                (setenv "XDG_CONFIG_DIRS" (string-append #$output "/etc/xdg"))
                (setenv "HOME" (getcwd))
                (invoke
                 "sbcl" "--noinform" "--non-interactive"
                 "--no-sysinit" "--no-userinit"
                 "--eval" "(require :asdf)"
                 "--eval" "(asdf:load-system \"kli\")"
                 "--eval"
                 (format #f "(progn
  (buildlisp/resources:register-resource-root \"kli/tui/style\" #p\"~a/kli/tui/style/\")
  (buildlisp/resources:register-resource-root \"kli/skills\" #p\"~a/kli/skills/\"))"
                         data data)
                 "--eval" "(kli/app:build-boot-snapshot)"
                 "--eval"
                 (format #f "(sb-ext:save-lisp-and-die ~s
  :executable t
  :save-runtime-options t
  :toplevel (lambda ()
              (uiop:setup-temporary-directory)
              (kli/app:dispatch-main)))"
                         image))))))))
    (inputs
     (list sbcl-3bmd
           sbcl-cl+ssl
           sbcl-cl-base64
           sbcl-cl-difflib
           sbcl-cl-ppcre
           sbcl-cl-sqlite
           sbcl-colorize
           sbcl-drakma
           sbcl-ironclad
           sbcl-jzon
           sbcl-let-over-lambda
           sbcl-paren-repair
           sbcl-usocket
           sbcl-websocket-driver))
    (home-page "https://docs.kleisli.io/kli")
    (synopsis "Extensible coding agent running in a live SBCL image")
    (description
     "kli is a terminal coding agent whose model providers, tools, agent loop
and TUI are all extensions that can be installed, retracted or hot-patched from
the REPL.  It talks to OpenAI, Codex and OpenAI-compatible endpoints, and gives
the model bash, Lisp eval and anchor-validated file editing tools.  kli runs
those tools with the full privileges of its process; confine it with a
container or VM for unattended use.")
    (license license:expat)))
