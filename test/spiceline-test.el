;;; spiceline-test.el --- Tests for spiceline -*- lexical-binding: t -*-

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'spiceline)

(defun spiceline-test--text (&optional inactive)
  "Return the text drawn for the current buffer, as if not selected if INACTIVE."
  (save-window-excursion
    (switch-to-buffer (current-buffer))
    (cl-letf (((symbol-function 'mode-line-window-selected-p)
               (lambda () (not inactive)))
              ;; The batch terminal is narrow; do not drop segments.
              ((symbol-function 'window-pixel-width) (lambda (&rest _) 1000)))
      (substring-no-properties (spiceline--render)))))

(ert-deftest spiceline-mode-restores-format ()
  (let ((before (default-value 'mode-line-format)))
    (spiceline-mode 1)
    (should (eq (default-value 'mode-line-format) spiceline--format))
    (spiceline-mode 1)
    (spiceline-mode -1)
    (should (equal (default-value 'mode-line-format) before))
    (should-not (memq 'spiceline-refresh enable-theme-functions))
    (should-not spiceline--timer)))

(ert-deftest spiceline-renders-every-default-segment ()
  (with-temp-buffer
    (rename-buffer "spice" t)
    (let ((text (spiceline-test--text)))
      (should (string-search "spice" text))
      (should-not (string-match-p "[!?][a-z]" text)))))

(ert-deftest spiceline-escapes-percent ()
  (with-temp-buffer
    (rename-buffer "100%b" t)
    (let ((spiceline-left '((base buffer-name))) (spiceline-right nil))
      (should (string-search "100%%b" (spiceline-test--text))))
    (should (equal-including-properties
             (spiceline--escape (propertize "1%" 'face 'bold))
             (propertize "1%%" 'face 'bold)))))

(ert-deftest spiceline-contains-errors ()
  (put 'spiceline-test-bad 'spiceline-segment (lambda () (error "Oops")))
  (with-temp-buffer
    (let ((spiceline-left '((base spiceline-test-bad no-such-segment "ok")))
          (spiceline-right nil))
      (should (string-search "!spiceline-test-bad ?no-such-segment ok"
                             (spiceline-test--text))))))

(ert-deftest spiceline-group-options ()
  (with-temp-buffer
    (let ((spiceline-left '((accent :join "|" "a" "b")
                            (base :active-only t "c")
                            (fill "" "")))
          (spiceline-right nil))
      (should (string-search " a | b " (spiceline-test--text)))
      (should (string-search "c" (spiceline-test--text)))
      (should-not (string-search "c" (spiceline-test--text 'inactive))))))

(ert-deftest spiceline-drops-segments-in-order ()
  (put 'spiceline-test-a 'spiceline-segment (lambda () "AAAAAAAAAA"))
  (put 'spiceline-test-b 'spiceline-segment (lambda () "BBBBBBBBBB"))
  (put 'spiceline-test-c 'spiceline-segment (lambda () "CCCCCCCCCC"))
  (let ((spiceline-left '((base spiceline-test-a spiceline-test-b
                                spiceline-test-c)))
        (spiceline-right nil)
        (spiceline-drop-order '(spiceline-test-b spiceline-test-a)))
    (cl-flet ((draw (width)
                (cl-letf (((symbol-function 'window-pixel-width)
                           (lambda (&rest _) width)))
                  (string-trim (substring-no-properties (spiceline--render))))))
      (should (equal (draw 40) "AAAAAAAAAA BBBBBBBBBB CCCCCCCCCC"))
      (should (equal (draw 25) "AAAAAAAAAA CCCCCCCCCC"))
      ;; Segments that are not in the list stay, whatever the width.
      (should (equal (draw 5) "CCCCCCCCCC")))))

(ert-deftest spiceline-shortens-paths ()
  (let ((spiceline-path-max-width 10))
    (should (equal (spiceline--shorten-path "src/lib/") "src/lib/"))
    (should (equal (spiceline--shorten-path "~/Repos/.config/emacs/")
                   "~/R/.c/emacs/"))
    (should (equal (spiceline--shorten-path "/usr/local/share/")
                   "/u/l/share/"))))

(ert-deftest spiceline-vc-branch ()
  (with-temp-buffer
    (dolist (it '((" Git-main" . "main") (" Git:feat/a-b:c" . "feat/a-b:c")
                  (" Hg@12" . "12")))
      (setq-local vc-mode (car it))
      (should (string-suffix-p
               (concat " " (cdr it))
               (substring-no-properties (spiceline-segment-vc)))))))

(ert-deftest spiceline-icons ()
  (dolist (icon spiceline--default-icons)
    (unless (memq (car icon) '(window-number time))
      (should (spiceline-icon (car icon)))))
  (dolist (n (number-sequence 1 9))
    (should (spiceline-icon
             (format (spiceline--icon-string 'window-number) n))))
  (let ((spiceline-icons '((saved . "S"))))
    (should (equal (spiceline-icon 'saved) "S"))
    ;; The other icons are still there, and `setf' works too.
    (should (spiceline-icon 'modified))
    (setf (alist-get 'modified spiceline-icons) (propertize "M" 'face 'bold))
    (should (equal-including-properties (spiceline-icon 'modified)
                                        (propertize "M" 'face 'bold)))
    (setf (alist-get 'vc spiceline-icons) "")
    (should-not (spiceline-icon 'vc)))
  ;; Every battery level has an icon.
  (dolist (charging '(t nil))
    (dolist (percent (number-sequence 0 100 5))
      (let ((spiceline--battery (cons percent charging)))
        (should (spiceline-segment-battery))))))

(ert-deftest spiceline-git-counts ()
  (skip-unless (executable-find "git"))
  (let* ((dir (make-temp-file "spiceline" t))
         (default-directory (file-name-as-directory dir))
         (file (expand-file-name "a.txt" dir))
         (process-environment
          (append '("GIT_CONFIG_GLOBAL=/dev/null" "GIT_CONFIG_SYSTEM=/dev/null")
                  process-environment)))
    (unwind-protect
        (progn
          (write-region "1\n2\n3\n" nil file)
          (dolist (args '(("init" "-q") ("add" ".")
                          ("-c" "user.name=t" "-c" "user.email=t@t"
                           "commit" "-qm" "x")))
            (should (zerop (apply #'call-process "git" nil nil nil args))))
          (write-region "1\n3\n4\n5\n" nil file)
          (with-current-buffer (find-file-noselect file)
            (spiceline--git-update)
            (with-timeout (10 (ert-fail "Git did not answer"))
              (while (not (and (plist-member spiceline--git :added)
                               (plist-member spiceline--git :ahead)))
                (accept-process-output nil 0.05)))
            (should (equal (plist-get spiceline--git :added) 2))
            (should (equal (plist-get spiceline--git :removed) 1))
            ;; There is no upstream branch.
            (should (equal (plist-get spiceline--git :ahead) 0))
            (kill-buffer)))
      (delete-directory dir t))))

(ert-deftest spiceline-border ()
  (cl-letf (((symbol-function 'face-background)
             (lambda (&rest _) "#000000"))
            ((symbol-function 'face-foreground)
             (lambda (face &rest _) (if (eq face 'error) "#ff0000" "#ffffff"))))
    (let ((spiceline--active t) (string "abc"))
      (let ((spiceline-border-color nil))
        (should-not (get-text-property
                     0 'face (spiceline--add-border (copy-sequence string)))))
      (let ((spiceline-border-color t))
        (should (equal (spiceline--border-color) "#737373")))
      (dolist (option '("#ff0000" error))
        (let ((spiceline-border-color option))
          (should (equal (get-text-property
                          2 'face (spiceline--add-border (copy-sequence string)))
                         '(:box (:line-width 1 :color "#ff0000"))))
          (let ((spiceline--active nil))
            (should (equal (spiceline--border-color) "#800000"))))))))

(ert-deftest spiceline-color-math ()
  (should (equal (spiceline--blend "#000000" "#ffffff" 0.5) "#808080"))
  (should (equal (spiceline--contrasting "#f5a97f" "#24273a" "#cad3f5")
                 "#24273a"))
  (should-not (spiceline--color "unspecified-bg")))

(provide 'spiceline-test)
;;; spiceline-test.el ends here
