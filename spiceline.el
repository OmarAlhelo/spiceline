;;; spiceline.el --- A simple, good-looking mode line -*- lexical-binding: t -*-

;; Copyright (C) 2026  Omar Alhelou

;; Author: Omar Alhelou
;; Package-Requires: ((emacs "29.1") (nerd-icons "0.1.0"))
;; Version: 0.1.0
;; Keywords: convenience, faces, mode-line
;; URL: https://github.com/OmarAlhelo/spiceline

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
;; General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; spiceline looks like spaceline-all-the-icons: colored groups of
;; segments, joined by slanted (or arrow, round, wavy) separators, with
;; icons throughout.  It does not use powerline, spaceline or
;; all-the-icons, only nerd-icons and what ships with Emacs.
;;
;;   (spiceline-mode 1)
;;
;; What is shown is plain data, see `spiceline-left' and
;; `spiceline-right'.  Add segments with `spiceline-define-segment'.
;; Colors are derived from the current theme; every face can be
;; customized, and `spiceline-accent-color' changes the main one.

;;; Code:

(require 'cl-lib)
(require 'map)
(require 'nerd-icons)
(require 'project)
(require 'seq)
(require 'subr-x)

(defvar battery-status-function)
(defvar flycheck-current-errors)
(defvar lsp-mode)
(defvar multiple-cursors-mode)
(defvar text-scale-mode-amount)
(defvar which-func-table)
(declare-function eglot-current-server "eglot")
(declare-function eglot-managed-p "eglot")
(declare-function eglot-project-nickname "eglot")
(declare-function flycheck-count-errors "ext:flycheck")
(declare-function flymake-diagnostic-type "flymake")
(declare-function flymake-diagnostics "flymake")
(declare-function mc/num-cursors "ext:multiple-cursors-core")
(declare-function winum-get-number "ext:winum")

;;;; Options

(defgroup spiceline nil
  "A simple, good-looking mode line."
  :group 'mode-line
  :prefix "spiceline-")

(defun spiceline--set (symbol value)
  "Set SYMBOL to VALUE and redraw; the `:set' function of spiceline options."
  (set-default symbol value)
  (when (fboundp 'spiceline-refresh)
    (spiceline-refresh)))

(defconst spiceline--layout-type
  '(repeat
    (cons :tag "Group"
          (choice :tag "Role" (const accent) (const primary)
                  (const base) (const fill) face)
          (repeat :tag "Segments and options" sexp)))
  "Customization type of the layout options.")

(defcustom spiceline-left
  '((accent modified dedicated window-number buffer-size)
    (primary project mode-icon buffer-name)
    (accent :join "|" process position selection narrowed macro
            multiple-cursors text-scale)
    (base :active-only t :join "·" vc git-sync git-diff diagnostics lsp)
    (fill :active-only t which-function))
  "Groups shown on the left side of the mode line.

Each group is (ROLE [OPTION VALUE]... SEGMENT...).

ROLE picks the colors: `accent', `primary', `base' or `fill', or any
face.  A SEGMENT is the name of something defined with
`spiceline-define-segment', or a string shown as it is.  A group whose
segments are all empty is not shown.

The options are:
  :join STRING     text put between the segments of the group
  :active-only t   hide the group in windows that are not selected

Set it buffer-locally, say in a mode hook, to give a mode its own
layout."
  :type spiceline--layout-type
  :set #'spiceline--set)

(defcustom spiceline-right
  '((fill :active-only t misc)
    (base :active-only t buffer-position)
    (primary :join "|" remote time))
  "Groups shown on the right side of the mode line.
The format is that of `spiceline-left'."
  :type spiceline--layout-type
  :set #'spiceline--set)

(defcustom spiceline-drop-order
  '(misc which-function buffer-size lsp hud buffer-position project
         git-diff git-sync remote time diagnostics vc process selection)
  "Segments to hide when the window is too narrow, first to go first.
Segments that are not listed are never hidden."
  :type '(repeat symbol)
  :set #'spiceline--set)

(defcustom spiceline-separator 'slant
  "Shape of the separators between groups."
  :type '(choice (const :tag "Slant" slant)
                 (const :tag "Arrow" arrow)
                 (const :tag "Round" round)
                 (const :tag "Wave" wave)
                 (const :tag "None" nil))
  :set #'spiceline--set)

(defcustom spiceline-height 1.4
  "Height of the mode line.
A float is a multiple of the height of a line of text, an integer is a
number of pixels.  The mode line is never less tall than its text."
  :type '(choice (float :tag "Lines") (integer :tag "Pixels"))
  :set #'spiceline--set)

(defcustom spiceline-accent-color 'warning
  "Color of the `accent' groups.
A color such as \"#f5a97f\", or a face whose foreground is used, so
that the accent follows the theme."
  :type '(choice color face)
  :set #'spiceline--set)

(defcustom spiceline-accent-function nil
  "Function that picks the face of the `accent' groups, or nil.
It is called without arguments in the buffer whose mode line is drawn,
for the selected window only.  It returns a face, or nil to use
`spiceline-accent'.  See `spiceline-accent-by-buffer-state'."
  :type '(choice (const :tag "Always the same" nil)
                 (const :tag "By buffer state" spiceline-accent-by-buffer-state)
                 function)
  :set #'spiceline--set)

(defcustom spiceline-border-color nil
  "Color of a thin border around the mode line, or nil for no border.
If t, it is computed from the colors of the theme.  It can also be a
color such as \"#6e738d\", or a face whose foreground is used.  It is
dimmer in windows that are not selected."
  :type '(choice (const :tag "No border" nil)
                 (const :tag "From the theme" t)
                 color face)
  :set #'spiceline--set)

(defcustom spiceline-icon-scale 1.1
  "Size of the icons relative to the text."
  :type 'float
  :set #'spiceline--set)

(defcustom spiceline-color-mode-icon nil
  "Whether the `mode-icon' segment keeps the icon's own color."
  :type 'boolean
  :set #'spiceline--set)

(defconst spiceline--default-icons
  '((saved             . "nf-md-link_variant")
    (modified          . "nf-md-link_variant_off")
    (read-only         . "nf-md-lock")
    (dedicated         . "nf-md-pin")
    (window-number     . "nf-md-numeric_%d_circle_outline")
    (selection         . "nf-md-pencil")
    (narrowed          . "nf-md-filter")
    (macro             . "nf-md-record_rec")
    (multiple-cursors  . "nf-md-cursor_text")
    (text-scale        . "nf-md-magnify")
    (vc                . "nf-dev-git_branch")
    (ahead             . "nf-md-arrow_up")
    (behind            . "nf-md-arrow_down")
    (added             . "nf-oct-diff_added")
    (removed           . "nf-oct-diff_removed")
    (error             . "nf-md-close_circle")
    (warning           . "nf-md-alert")
    (note              . "nf-md-information")
    (clean             . "nf-md-check_circle")
    (lsp               . "nf-md-rocket_launch")
    (which-function    . "nf-md-function_variant")
    (remote            . "nf-md-server_network")
    (time              . "nf-md-clock_time_%s_outline"))
  "Icons used for what is not in `spiceline-icons'.")

(defcustom spiceline-icons nil
  "Icons to use instead of the default ones, as an alist of (NAME . ICON).
Only list the icons to change; `spiceline--default-icons' has all the
names.

An ICON starting with \"nf-\" is the name of a Nerd Font icon, to be
looked up with \\[nerd-icons-insert]; any other string is shown as it
is, with its text properties.  An empty string hides the icon.  In
`window-number', %d is the number; in `time', %s is the hour spelled
out, \"one\" to \"twelve\"."
  :type '(alist :key-type symbol :value-type string)
  :set #'spiceline--set)

(defcustom spiceline-show-path t
  "Whether `buffer-name' shows the directory of the file.
It is relative to the project, if any, and only shown in the selected
window."
  :type 'boolean
  :set #'spiceline--set)

(defcustom spiceline-path-max-width 30
  "Directories longer than this many characters are abbreviated.
All parent directories are then reduced to their first letter."
  :type 'natnum
  :set #'spiceline--set)

(defcustom spiceline-diagnostics-style 'counts
  "How the `diagnostics' segment shows Flymake or Flycheck results."
  :type '(choice (const :tag "A count for each severity" counts)
                 (const :tag "One total, as in \"5 Issues\"" summary))
  :set #'spiceline--set)

(defcustom spiceline-time-format "%H:%M"
  "Format of the `time' segment, see `format-time-string'."
  :type 'string
  :set #'spiceline--set)

;;;; Cache

(defvar spiceline--cache (make-hash-table :test #'equal)
  "Cache of icons, images and keymaps.  See `spiceline-refresh'.")

(defmacro spiceline--cached (key &rest body)
  "Return the cached value for KEY, running BODY to compute it once."
  (declare (indent 1) (debug t))
  (cl-with-gensyms (k value)
    `(let* ((,k ,key)
            (,value (gethash ,k spiceline--cache 'none)))
       (if (eq ,value 'none)
           (puthash ,k (progn ,@body) spiceline--cache)
         ,value))))

;;;; Faces

;; These are only fallbacks: `spiceline--derive-faces' replaces the
;; default specs with colors computed from the theme.  Themes and user
;; customizations still take precedence over those.

(defface spiceline-accent
  '((t :background "#d08770" :foreground "#2e3440"))
  "Face for `accent' groups.")

(defface spiceline-accent-modified
  '((t :background "#bf616a" :foreground "#2e3440"))
  "Face for `accent' groups in modified buffers.
Only used with `spiceline-accent-by-buffer-state'.")

(defface spiceline-accent-read-only
  '((t :background "#81a1c1" :foreground "#2e3440"))
  "Face for `accent' groups in read-only buffers.
Only used with `spiceline-accent-by-buffer-state'.")

(defface spiceline-primary '((t :inherit mode-line-active))
  "Face for `primary' groups.")

(defface spiceline-base '((t :inherit mode-line-active))
  "Face for `base' groups.")

(defface spiceline-fill '((t :inherit mode-line-active))
  "Face for `fill' groups and the empty middle of the mode line.")

(defface spiceline-inactive '((t :inherit mode-line-inactive))
  "Face for all groups in windows that are not selected.")

(defface spiceline-inactive-fill '((t :inherit mode-line-inactive))
  "Face for the rest of the mode line in windows that are not selected.")

(defface spiceline-buffer-name '((t :weight bold))
  "Face for the buffer name in the selected window.")

(defface spiceline-note '((t :inherit font-lock-function-name-face))
  "Face for the number of notes in the `diagnostics' segment.")

(defface spiceline-hover '((t :inherit mode-line-highlight :box nil))
  "Face for clickable segments under the mouse.")

(defun spiceline--color (color)
  "Return COLOR as \"#rrggbb\", or nil if it is not a usable color."
  (when (stringp color)
    (spiceline--cached color
      (when-let* ((rgb (color-values color)))
        (apply #'format "#%02x%02x%02x"
               (mapcar (lambda (c) (ash c -8)) rgb))))))

(defun spiceline--blend (color other amount)
  "Mix AMOUNT, from 0 to 1, of OTHER into COLOR."
  (apply #'format "#%02x%02x%02x"
         (cl-mapcar (lambda (a b)
                      (round (+ (* (- 1 amount) (ash a -8))
                                (* amount (ash b -8)))))
                    (color-values color) (color-values other))))

(defun spiceline--contrasting (color &rest candidates)
  "Return the one of CANDIDATES that reads best on top of COLOR."
  (let ((light (lambda (c) (apply #'+ (cl-mapcar #'* '(0.299 0.587 0.114)
                                                 (color-values c))))))
    (car (seq-sort-by (lambda (c) (abs (- (funcall light c)
                                          (funcall light color))))
                      #'> candidates))))

(defun spiceline--set-default-face (face &rest attributes)
  "Make ATTRIBUTES the default look of FACE.
Themes and user customizations of FACE take precedence."
  (face-spec-set face
                 `((t ,@attributes :box nil :underline nil :overline nil))
                 'face-defface-spec))

(defun spiceline--derive-faces (&rest _)
  "Compute the default colors of the faces from the current theme."
  (let ((bg (spiceline--color (face-background 'default nil t)))
        (fg (spiceline--color (face-foreground 'default nil t))))
    ;; A terminal does not always know its colors: keep the fallbacks.
    (when (and bg fg)
      (let* ((line (or (spiceline--color
                        (face-background 'mode-line-active nil t))
                       bg))
             (line-fg (or (spiceline--color
                           (face-foreground 'mode-line-active nil t))
                          fg))
             (off (or (spiceline--color
                       (face-background 'mode-line-inactive nil t))
                      line))
             (off-fg (spiceline--blend off fg 0.5))
             (face-color (lambda (face)
                           (spiceline--color (face-foreground face nil t))))
             (accent (or (if (stringp spiceline-accent-color)
                             (spiceline--color spiceline-accent-color)
                           (and (facep spiceline-accent-color)
                                (funcall face-color spiceline-accent-color)))
                         fg)))
        (dolist (it `((spiceline-accent . ,accent)
                      (spiceline-accent-modified
                       . ,(or (funcall face-color 'error) accent))
                      (spiceline-accent-read-only
                       . ,(or (funcall face-color 'font-lock-function-name-face)
                              accent))))
          (spiceline--set-default-face
           (car it) :background (cdr it)
           :foreground (spiceline--contrasting (cdr it) bg fg)))
        (spiceline--set-default-face
         'spiceline-primary
         :background (spiceline--blend line fg 0.18) :foreground line-fg)
        (spiceline--set-default-face
         'spiceline-base
         :background (spiceline--blend line fg 0.07) :foreground line-fg)
        (spiceline--set-default-face
         'spiceline-fill
         :background line :foreground (spiceline--blend line line-fg 0.7))
        (spiceline--set-default-face
         'spiceline-inactive
         :background (spiceline--blend off fg 0.07) :foreground off-fg)
        (spiceline--set-default-face
         'spiceline-inactive-fill :background off :foreground off-fg)
        (spiceline--set-default-face
         'spiceline-buffer-name :foreground accent :weight 'bold)))))

(defun spiceline-accent-by-buffer-state ()
  "Pick the accent face by whether the buffer is read-only or modified.
For use as `spiceline-accent-function'."
  (cond (buffer-read-only 'spiceline-accent-read-only)
        ((and buffer-file-name (buffer-modified-p))
         'spiceline-accent-modified)))

;;;; Writing segments

(defvar spiceline--active nil
  "Whether the mode line being drawn is that of the selected window.")

(defun spiceline-active-p ()
  "Return non-nil when drawing the mode line of the selected window."
  spiceline--active)

(defmacro spiceline-define-segment (name docstring &rest body)
  "Define a segment called NAME, to be used in `spiceline-left' and so on.
DOCSTRING describes it.  BODY runs in the buffer and window whose mode
line is drawn, and returns the string to show, or nil to show nothing.
It runs often, so it should be fast.

See `spiceline-icon' and `spiceline-button' for useful helpers."
  (declare (indent defun) (doc-string 2)
           (debug (&define name stringp def-body)))
  (let ((function (intern (format "spiceline-segment-%s" name))))
    `(progn
       (defun ,function () ,docstring ,@body)
       (put ',name 'spiceline-segment #',function))))

(defconst spiceline--icon-functions
  '(("md" . nerd-icons-mdicon) ("fa" . nerd-icons-faicon)
    ("oct" . nerd-icons-octicon) ("cod" . nerd-icons-codicon)
    ("dev" . nerd-icons-devicon) ("weather" . nerd-icons-wicon)
    ("custom" . nerd-icons-sucicon) ("seti" . nerd-icons-sucicon)
    ("linux" . nerd-icons-flicon) ("pl" . nerd-icons-powerline)
    ("ple" . nerd-icons-powerline) ("iec" . nerd-icons-ipsicon)
    ("pom" . nerd-icons-pomicon))
  "Alist from the prefix of an icon name to the function that inserts it.")

(defun spiceline--restyle-icon (icon &optional keep-color)
  "Return the Nerd Font ICON scaled, without its color unless KEEP-COLOR."
  (let* ((face (get-text-property 0 'face icon))
         (color (and keep-color (plist-get face :inherit))))
    (propertize (substring-no-properties icon)
                'face `( :family ,(or (plist-get face :family)
                                      nerd-icons-font-family)
                         :height ,spiceline-icon-scale
                         ,@(and color `(:inherit ,color))))))

(defun spiceline--icon-string (name)
  "Return the icon configured for NAME, a symbol, or an empty string."
  (or (cdr (or (assq name spiceline-icons)
               (assq name spiceline--default-icons)))
      ""))

(defun spiceline-icon (name &optional face)
  "Return the icon NAME as a string, optionally in FACE.
NAME is a symbol as in `spiceline-icons', the name of a Nerd Font icon such as
\"nf-md-lock\", or any other string."
  (let ((icon (if (symbolp name) (spiceline--icon-string name) name)))
    (when (and icon (not (equal icon "")))
      (spiceline--cached (list 'icon icon face spiceline-icon-scale)
        (let* ((prefix (and (string-match "\\`nf-\\([a-z]+\\)-" icon)
                            (match-string 1 icon)))
               (function (cdr (assoc prefix spiceline--icon-functions)))
               (string (if function
                           (spiceline--restyle-icon (funcall function icon))
                         (copy-sequence icon))))
          (when face
            (add-face-text-property 0 (length string) face nil string))
          string)))))

(defun spiceline--join (separator &rest strings)
  "Join the STRINGS that are neither nil nor empty with SEPARATOR."
  (string-join (seq-remove (lambda (s) (member s '(nil ""))) strings)
               separator))

(defun spiceline--keymap (command)
  "Return a mode line keymap that runs COMMAND in the clicked window."
  (spiceline--cached (list 'keymap command)
    (let ((map (make-sparse-keymap)))
      (define-key map [mode-line mouse-1]
                  (lambda (event)
                    (interactive "e")
                    (select-window (posn-window (event-start event)))
                    (call-interactively command)
                    (force-mode-line-update)))
      map)))

(defun spiceline-button (string help &optional command)
  "Return STRING with HELP as its tooltip, running COMMAND when clicked."
  (apply #'propertize string 'help-echo help
         (when command
           (list 'mouse-face 'spiceline-hover
                 'local-map (spiceline--keymap command)))))

;;;; Git

;; Git is run in the background when something may have changed, never
;; while drawing the mode line.

(defvar-local spiceline--git nil
  "Plist with the :added, :removed, :ahead and :behind counts of the file.")

(defvar-local spiceline--git-time 0
  "When `spiceline--git' was last updated.")

(defun spiceline--git-run (args callback)
  "Run Git with ARGS, then CALLBACK with its output in the current buffer.
CALLBACK gets an empty string if Git fails."
  (let ((buffer (current-buffer))
        (output (generate-new-buffer " *spiceline-git*" t)))
    (condition-case nil
        (make-process
         :name "spiceline-git" :buffer output :noquery t
         :connection-type 'pipe
         :command `("git" "--no-optional-locks" ,@args)
         :sentinel
         (lambda (process _event)
           (unless (process-live-p process)
             (let ((text (if (and (zerop (process-exit-status process))
                                  (buffer-live-p output))
                             (with-current-buffer output (buffer-string))
                           "")))
               (when (buffer-live-p output) (kill-buffer output))
               (when (buffer-live-p buffer)
                 (with-current-buffer buffer
                   (funcall callback text)
                   (force-mode-line-update)))))))
      (file-error (kill-buffer output)))))

(defun spiceline--git-store (text keys)
  "Store the two numbers at the start of TEXT under KEYS."
  (let ((found (string-match "\\`\\([0-9]+\\)\t\\([0-9]+\\)" text)))
    (dolist (i '(1 2))
      (setq spiceline--git
            (plist-put spiceline--git (nth (1- i) keys)
                       (if found (string-to-number (match-string i text)) 0))))))

(defun spiceline--git-update ()
  "Update the Git information of the current buffer."
  (when (and buffer-file-name vc-mode
             (string-match-p "\\` *Git" vc-mode)
             (not (file-remote-p buffer-file-name)))
    (setq spiceline--git-time (float-time))
    (let* ((file (file-truename buffer-file-name))
           (default-directory (file-name-directory file)))
      (when (file-directory-p default-directory)
        (spiceline--git-run
         (list "diff" "--no-ext-diff" "--numstat" "HEAD" "--"
               (file-name-nondirectory file))
         (lambda (text) (spiceline--git-store text '(:added :removed))))
        (spiceline--git-run
         '("rev-list" "--left-right" "--count" "@{upstream}...HEAD")
         (lambda (text) (spiceline--git-store text '(:behind :ahead))))))))

(defun spiceline--git-update-visible (&rest _)
  "Update the Git information of all buffers shown in a window."
  (dolist (buffer (delete-dups
                   (mapcan (lambda (frame)
                             (mapcar #'window-buffer (window-list frame 'no)))
                           (frame-list))))
    (with-current-buffer buffer (spiceline--git-update))))

(defun spiceline--git-window-change (&rest _)
  "Update the Git information of the selected buffer if it may be stale."
  (with-current-buffer (window-buffer)
    (when (> (- (float-time) spiceline--git-time) 10)
      (spiceline--git-update))))

;;;; Segments

(spiceline-define-segment modified
  "Whether the buffer is saved, modified or read-only.  Click to toggle
read-only."
  (pcase-let ((`(,icon . ,help)
               (cond (buffer-read-only '(read-only . "Read-only"))
                     ((buffer-modified-p) '(modified . "Modified"))
                     (t '(saved . "Saved")))))
    (spiceline-button (spiceline-icon icon)
                      (concat help "\nmouse-1: toggle read-only")
                      #'read-only-mode)))

(defun spiceline-toggle-dedicated ()
  "Toggle whether the selected window is dedicated to its buffer."
  (interactive)
  (set-window-dedicated-p nil (not (window-dedicated-p)))
  (force-mode-line-update))

(spiceline-define-segment dedicated
  "Whether the window is dedicated to its buffer."
  (when (window-dedicated-p)
    (spiceline-button (spiceline-icon 'dedicated)
                      "Dedicated window\nmouse-1: undedicate"
                      #'spiceline-toggle-dedicated)))

(defun spiceline--windows ()
  "Return the windows of the selected frame in the order they are numbered."
  (window-list nil 'no-minibuffer (frame-first-window)))

(defun spiceline-select-window (number)
  "Select the window that shows NUMBER in its mode line."
  (interactive "NWindow: ")
  (select-window (or (nth (1- number) (spiceline--windows))
                     (user-error "No window %d" number))))

(spiceline-define-segment window-number
  "Number of the window, if there are several.
See `spiceline-select-window'.  The number is that of `winum-mode' when
it is enabled."
  (let ((windows (spiceline--windows)))
    (when (cdr windows)
      (when-let* ((number (if (bound-and-true-p winum-mode)
                              (winum-get-number)
                            (when-let* ((i (seq-position windows
                                                         (selected-window))))
                              (1+ i)))))
        (if (<= 1 number 9)
            (spiceline-icon
             (format (spiceline--icon-string 'window-number) number))
          (number-to-string number))))))

(spiceline-define-segment buffer-size
  "Size of the buffer."
  (format-mode-line "%I"))

(defvar-local spiceline--project nil
  "Cached project of the buffer, as (DIRECTORY ROOT NAME).")

(defun spiceline--project ()
  "Return the project of the buffer as (ROOT NAME), or nil."
  (unless (equal (car spiceline--project) default-directory)
    (setq spiceline--project
          (cons default-directory
                ;; Looking for a project on a remote host is too slow.
                (unless (file-remote-p default-directory)
                  (when-let* ((project (ignore-errors (project-current))))
                    (list (project-root project) (project-name project)))))))
  (cdr spiceline--project))

(spiceline-define-segment project
  "Name of the project.  Click to switch to another one."
  (when-let* ((project (spiceline--project)))
    (concat (spiceline-button (cadr project)
                              (format "Project %s\nmouse-1: switch project"
                                      (abbreviate-file-name (car project)))
                              #'project-switch-project)
            " |")))

(defun spiceline--mode-icon ()
  "Return the icon of the buffer, or nil if there is none."
  (let ((icon (nerd-icons-icon-for-buffer)))
    (and (stringp icon) (not (equal icon ""))
         (spiceline--restyle-icon icon (and spiceline-color-mode-icon
                                            (spiceline-active-p))))))

(spiceline-define-segment mode-icon
  "Icon of the major mode, or its name if it has no icon."
  (spiceline-button (or (spiceline--mode-icon) (format-mode-line mode-name))
                    (format "%s\nmouse-1: describe mode"
                            (format-mode-line mode-name))
                    #'describe-mode))

(defvar-local spiceline--path nil
  "Cached directory of the file, as (KEY . STRING).")

(defun spiceline--shorten-path (path)
  "Reduce the directories in PATH but the last to one letter, if too long."
  (if (<= (length path) spiceline-path-max-width)
      path
    (let ((parts (split-string (directory-file-name path) "/")))
      (concat (mapconcat (lambda (part)
                           (substring part 0 (min (length part)
                                                  (if (string-prefix-p "." part)
                                                      2 1))))
                         (butlast parts) "/")
              "/" (car (last parts)) "/"))))

(defun spiceline--path ()
  "Return the directory to show in front of the file name."
  (let ((key (list buffer-file-name default-directory
                   spiceline-path-max-width)))
    (unless (equal key (car spiceline--path))
      (let* ((root (car (spiceline--project)))
             (dir (file-name-directory buffer-file-name))
             (dir (if (and root (string-prefix-p (expand-file-name root) dir))
                      (substring dir (length (expand-file-name root)))
                    (abbreviate-file-name
                     (or (file-remote-p dir 'localname) dir)))))
        (setq spiceline--path (cons key (spiceline--shorten-path dir)))))
    (cdr spiceline--path)))

(spiceline-define-segment buffer-name
  "Name of the buffer, after the directory of its file.  Click to open
another file."
  (let* ((path (and spiceline-show-path (spiceline-active-p) buffer-file-name
                    (spiceline--path)))
         (name (if path
                   (file-name-nondirectory buffer-file-name)
                 (buffer-name))))
    (spiceline-button
     (concat path (if (spiceline-active-p)
                      (propertize name 'face 'spiceline-buffer-name)
                    name))
     (format "%s\nmouse-1: find file"
             (if buffer-file-name (abbreviate-file-name buffer-file-name)
               (buffer-name)))
     #'find-file)))

(spiceline-define-segment process
  "Status of the process of the buffer, from `mode-line-process'."
  (when mode-line-process
    (string-trim (format-mode-line mode-line-process))))

(spiceline-define-segment position
  "Line and column.  Click to go to a line."
  (spiceline-button (format-mode-line "%l:%c")
                    "Line:Column\nmouse-1: go to line" #'goto-line))

(spiceline-define-segment selection
  "Number of lines and characters in the region, in the selected window."
  (when (and (use-region-p) (spiceline-active-p))
    (spiceline--join " " (spiceline-icon 'selection)
                     (format "%dL %dC"
                             (count-lines (region-beginning) (region-end))
                             (- (region-end) (region-beginning))))))

(spiceline-define-segment narrowed
  "Whether the buffer is narrowed.  Click to widen."
  (when (buffer-narrowed-p)
    (spiceline-button (spiceline-icon 'narrowed)
                      "Narrowed\nmouse-1: widen" #'widen)))

(spiceline-define-segment macro
  "Whether a keyboard macro is being recorded."
  (when (and defining-kbd-macro (spiceline-active-p))
    (spiceline-button (spiceline-icon 'macro) "Recording a macro")))

(spiceline-define-segment multiple-cursors
  "Number of cursors of `multiple-cursors-mode'."
  (when (bound-and-true-p multiple-cursors-mode)
    (spiceline--join " " (spiceline-icon 'multiple-cursors)
                     (number-to-string (mc/num-cursors)))))

(spiceline-define-segment text-scale
  "How much the text is scaled."
  (when (and (bound-and-true-p text-scale-mode)
             (not (zerop text-scale-mode-amount)))
    (spiceline--join " " (spiceline-icon 'text-scale)
                     (format "%+d" text-scale-mode-amount))))

(spiceline-define-segment vc
  "Branch, or whatever the version control system tells."
  (when-let* ((vc (and vc-mode (string-trim (substring-no-properties
                                             vc-mode)))))
    (spiceline-button
     (spiceline--join " " (spiceline-icon 'vc)
                      ;; "Git-main", "Git:main", "Hg@1234" and so on
                      (replace-regexp-in-string "\\`[A-Za-z]+[-:@!?]" "" vc))
     (format "%s\nmouse-1: show the version control directory" vc)
     (if (fboundp 'magit-status) 'magit-status #'vc-dir))))

(spiceline-define-segment git-sync
  "Number of commits ahead of and behind the upstream branch."
  (pcase-let (((map :ahead :behind) spiceline--git))
    (spiceline--join
     " "
     (and ahead (> ahead 0)
          (concat (spiceline-icon 'ahead) (number-to-string ahead)))
     (and behind (> behind 0)
          (concat (spiceline-icon 'behind) (number-to-string behind))))))

(spiceline-define-segment git-diff
  "Number of lines added and removed in the file since the last commit."
  (pcase-let (((map :added :removed) spiceline--git))
    (spiceline-button
     (spiceline--join
      " "
      (and added (> added 0) (spiceline--count 'added added 'success))
      (and removed (> removed 0) (spiceline--count 'removed removed 'error)))
     "Uncommitted changes\nmouse-1: show the diff" #'vc-diff)))

(defun spiceline--count (icon count face)
  "Return ICON followed by COUNT, in FACE if the window is selected."
  (let ((face (and (spiceline-active-p) face)))
    (concat (spiceline-icon icon face) " "
            (propertize (format "%s" count) 'face face))))

(defun spiceline--flymake-counts ()
  "Return the number of Flymake errors, warnings and notes."
  (let ((errors 0) (warnings 0) (notes 0))
    (dolist (diagnostic (flymake-diagnostics))
      (let ((type (flymake-diagnostic-type diagnostic)))
        (pcase (or (get type 'flymake-category) type)
          ((or 'flymake-error :error) (cl-incf errors))
          ((or 'flymake-warning :warning) (cl-incf warnings))
          (_ (cl-incf notes)))))
    (list errors warnings notes)))

(defun spiceline--flycheck-counts ()
  "Return the number of Flycheck errors, warnings and notes."
  (let ((counts (flycheck-count-errors flycheck-current-errors)))
    (list (alist-get 'error counts 0)
          (alist-get 'warning counts 0)
          (alist-get 'info counts 0))))

(spiceline-define-segment diagnostics
  "Errors, warnings and notes from Flymake or Flycheck.  Click to list
them."
  (when-let* ((mode (cond ((bound-and-true-p flymake-mode) 'flymake)
                          ((bound-and-true-p flycheck-mode) 'flycheck))))
    (pcase-let* ((`(,errors ,warnings ,notes)
                  (if (eq mode 'flymake) (spiceline--flymake-counts)
                    (spiceline--flycheck-counts)))
                 (total (+ errors warnings notes)))
      (spiceline-button
       (cond
        ((zerop total)
         (if (eq spiceline-diagnostics-style 'summary)
             (spiceline--count 'clean "No Issues" 'success)
           (spiceline-icon 'clean (and (spiceline-active-p) 'success))))
        ((eq spiceline-diagnostics-style 'summary)
         (let ((severity (cond ((> errors 0) 'error)
                               ((> warnings 0) 'warning)
                               (t 'note))))
           (spiceline--count severity
                             (format "%d Issue%s" total (if (= total 1) "" "s"))
                             (if (eq severity 'note) 'spiceline-note severity))))
        (t (spiceline--join
            " "
            (and (> errors 0) (spiceline--count 'error errors 'error))
            (and (> warnings 0) (spiceline--count 'warning warnings 'warning))
            (and (> notes 0) (spiceline--count 'note notes 'spiceline-note)))))
       (format "%d errors, %d warnings, %d notes\nmouse-1: list them"
               errors warnings notes)
       (if (eq mode 'flymake) 'flymake-show-buffer-diagnostics
         'flycheck-list-errors)))))

(spiceline-define-segment lsp
  "Whether a language server manages the buffer, with Eglot or lsp-mode."
  (cond
   ((and (fboundp 'eglot-managed-p) (eglot-managed-p))
    (spiceline-button (spiceline-icon 'lsp)
                      (format "Eglot: %s"
                              (if-let* ((server (eglot-current-server)))
                                  (eglot-project-nickname server)
                                "no server"))))
   ((bound-and-true-p lsp-mode)
    (spiceline-button (spiceline-icon 'lsp) "lsp-mode"))))

(spiceline-define-segment which-function
  "Name of the function around point, if `which-function-mode' is enabled."
  (when (bound-and-true-p which-function-mode)
    (when-let* ((name (gethash (selected-window) which-func-table)))
      (spiceline--join " " (spiceline-icon 'which-function) name))))

(spiceline-define-segment misc
  "What packages add to `mode-line-misc-info' and `global-mode-string'.
Eglot and `which-function-mode' have segments of their own and are left
out."
  (string-trim
   (format-mode-line
    (seq-remove (lambda (item)
                  (memq (car-safe item) '( eglot--managed-mode
                                           which-function-mode
                                           which-func-mode)))
                mode-line-misc-info))))

(spiceline-define-segment remote
  "Remote host of the buffer."
  (when-let* ((host (and default-directory
                         (file-remote-p default-directory 'host))))
    (spiceline--join " " (spiceline-icon 'remote) host)))

(spiceline-define-segment hud
  "Small bar that shows which part of the buffer is visible."
  (when (spiceline--images-p)
    (let* ((height (spiceline--height))
           (size (float (max 1 (buffer-size))))
           (top (floor (* height (/ (1- (window-start)) size))))
           (bottom (ceiling (* height (/ (1- (min (window-end) (point-max)))
                                         size))))
           ;; Stay visible, and within the mode line, in long buffers.
           (top (max 0 (min top (- height 3))))
           (bottom (max (+ top 3) (min bottom height))))
      (propertize
       " " 'display
       (spiceline--svg 10 height
                       (or (spiceline--color
                            (face-background (spiceline--face 'base) nil t))
                           "none")
                       (or (spiceline--color
                            (if (spiceline-active-p)
                                (face-background 'spiceline-accent nil t)
                              (face-foreground 'spiceline-inactive nil t)))
                           "gray")
                       (format "M0,%d H10 V%d H0 Z" top bottom))))))

(spiceline-define-segment buffer-position
  "Position in the buffer, as a percentage."
  (format-mode-line "%p"))

(spiceline-define-segment encoding
  "Encoding and line endings of the buffer, unless it is UTF-8 and Unix."
  (when buffer-file-coding-system
    (let* ((system buffer-file-coding-system)
           (base (coding-system-get system :mime-charset))
           (eol (pcase (coding-system-eol-type system) (1 "CRLF") (2 "CR"))))
      (spiceline--join " "
                       (unless (memq base '(nil utf-8 us-ascii))
                         (symbol-name base))
                       eol))))

(defvar spiceline--battery nil
  "Last known battery status, as (PERCENT . CHARGING).")

(defun spiceline--update-battery ()
  "Update `spiceline--battery' if the `battery' segment is in use."
  (when (memq 'battery (flatten-tree (list (default-value 'spiceline-left)
                                           (default-value 'spiceline-right))))
    (require 'battery)
    (setq spiceline--battery
          (when-let* ((status (and battery-status-function
                                   (ignore-errors
                                     (funcall battery-status-function))))
                      (percent (alist-get ?p status))
                      ((string-match-p "\\`[0-9.]+%?\\'" percent)))
            (cons (round (string-to-number percent))
                  (or (equal (alist-get ?b status) "+")
                      (equal (alist-get ?L status) "AC")))))))

(spiceline-define-segment battery
  "Charge of the battery.  It is updated once a minute."
  (pcase spiceline--battery
    (`(,percent . ,charging)
     (spiceline--count
      (let ((level (* 10 (round percent 10))))
        (format "nf-md-battery%s%s"
                (if charging "_charging" "")
                (if (= level 100) (if charging "_100" "")
                  (format "_%d" (max 10 level)))))
      (format "%d%%" percent)
      (cond (charging 'success) ((<= percent 20) 'error))))))

(spiceline-define-segment time
  "Time, with a clock that shows the hour."
  (let* ((time (current-time))
         (hour (mod (decoded-time-hour (decode-time time)) 12))
         (name (nth hour '("twelve" "one" "two" "three" "four" "five" "six"
                           "seven" "eight" "nine" "ten" "eleven"))))
    (spiceline-button
     (spiceline--join " " (format-time-string spiceline-time-format time)
                      (spiceline-icon
                       (format (spiceline--icon-string 'time) name)))
     (format-time-string "%A %e %B %Y" time))))

;;;; Drawing

(defun spiceline--images-p ()
  "Return non-nil if separators can be drawn as images."
  (and (display-graphic-p) (image-type-available-p 'svg)))

(defun spiceline--height ()
  "Return the height of the mode line in pixels.
The mode line is drawn with the buffer of its window current, so
buffer-local face remappings such as `text-scale-mode' and a buffer-local
`line-spacing' are ignored: they don't change the size of the mode line text."
  (if (integerp spiceline-height)
      spiceline-height
    (let ((face-remapping-alist (default-value 'face-remapping-alist))
          (line-spacing (default-value 'line-spacing)))
      (round (* spiceline-height (default-line-height))))))

(defun spiceline--svg (width height background color path)
  "Return a WIDTH by HEIGHT image of PATH in COLOR on BACKGROUND."
  (spiceline--cached (list 'svg width height background color path)
    (create-image
     (format "<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d'>\
<rect width='100%%' height='100%%' fill='%s'/><path d='%s' fill='%s'/></svg>"
             width height background path color)
     'svg t :ascent 'center :scale 1
     ;; Be as translucent as the groups in translucent frames.  This
     ;; needs a patched Emacs, see the README; others ignore it.
     :ns-alpha-background t)))

(defun spiceline--separator-image (color other side)
  "Return the separator between a group in COLOR and its neighbor in OTHER.
The shape grows out of the group towards the middle of the mode line,
which is to its right if SIDE is `left'."
  (let* ((h (spiceline--height))
         (w (round (* h (pcase spiceline-separator ('wave 0.8) (_ 0.5)))))
         ;; From the edge of the group at X to the tip at Y.
         (x (if (eq side 'left) 0 w))
         (y (- w x)))
    (spiceline--svg
     w h other color
     (pcase-exhaustive spiceline-separator
       ('slant (format "M%d,0 L%d,%d H%d Z" x y h x))
       ('arrow (format "M%d,0 L%d,%s L%d,%d Z" x y (/ h 2.0) x h))
       ('round (format "M%d,0 A%d,%s 0 0 %d %d,%d Z"
                       x w (/ h 2.0) (if (eq side 'left) 1 0) x h))
       ('wave (format "M%d,0 C%s,0 %s,%d %d,%d H%d Z"
                      x (/ w 2.0) (/ w 2.0) h y h x))))))

(defun spiceline--separator (face other side)
  "Return the separator between a group in FACE and its neighbor in OTHER.
SIDE is the side of the mode line, `left' or `right'."
  (let ((color (face-background face nil t))
        (other-color (face-background other nil t)))
    (cond
     ((or (null spiceline-separator) (equal color other-color)) "")
     ((and (spiceline--images-p)
           (spiceline--color color) (spiceline--color other-color))
      (propertize " "
                  'face other
                  'display (spiceline--separator-image
                            (spiceline--color color)
                            (spiceline--color other-color) side)))
     (t
      (propertize (let ((glyphs (pcase spiceline-separator
                                  ('arrow '("\xe0b0" . "\xe0b2"))
                                  ('round '("\xe0b4" . "\xe0b6"))
                                  (_ '("\xe0b8" . "\xe0ba")))))
                    (if (eq side 'left) (car glyphs) (cdr glyphs)))
                  'face `(:foreground ,color :background ,other-color))))))

(defun spiceline--strut (face)
  "Return an invisible string in FACE as tall as the mode line should be."
  (if-let* (((spiceline--images-p))
            (color (spiceline--color (face-background face nil t))))
      (propertize " " 'face face 'display
                  (spiceline--svg 1 (spiceline--height) color color "M0,0"))
    ""))

(defun spiceline--render-segment (segment)
  "Return the string for SEGMENT, or nil if it is empty.
An error in a segment is shown in its place, so that it does not take
the rest of the mode line down."
  (let ((string
         (cond
          ((stringp segment) segment)
          ((get segment 'spiceline-segment)
           (condition-case err
               (funcall (get segment 'spiceline-segment))
             (error (propertize (format "!%s" segment)
                                'face 'error
                                'help-echo (error-message-string err)))))
          (t (propertize (format "?%s" segment)
                         'face 'error
                         'help-echo "There is no segment with this name")))))
    (unless (member string '(nil "")) string)))

(defun spiceline--face (role)
  "Return the face for groups with ROLE."
  (cond
   ((not (spiceline-active-p))
    (if (eq role 'fill) 'spiceline-inactive-fill 'spiceline-inactive))
   ((eq role 'accent)
    (or (and spiceline-accent-function
             (ignore-errors (funcall spiceline-accent-function)))
        'spiceline-accent))
   (t (pcase role
        ('primary 'spiceline-primary)
        ('base 'spiceline-base)
        ('fill 'spiceline-fill)
        (face face)))))

(defun spiceline--group (group render)
  "Return GROUP as (FACE . STRING), or nil if it is empty.
RENDER is the function that turns a segment into a string."
  (let* ((face (spiceline--face (pop group)))
         (options (cl-loop while (keywordp (car group))
                           collect (pop group) collect (pop group))))
    (unless (and (plist-get options :active-only) (not (spiceline-active-p)))
      (when-let* ((strings (delq nil (mapcar render group))))
        (let* ((join (plist-get options :join))
               (string (concat " "
                               (string-join strings
                                            (if join (format " %s " join) " "))
                               " ")))
          (add-face-text-property 0 (length string) face t string)
          (cons face string))))))

(defun spiceline--side (side layout render)
  "Return the string for the groups of LAYOUT on SIDE, `left' or `right'.
RENDER is the function that turns a segment into a string."
  (let ((fill (spiceline--face 'fill))
        (groups (delq nil (mapcar (lambda (group)
                                    (spiceline--group group render))
                                  layout))))
    (if (eq side 'left)
        (cl-loop for ((face . string) . rest) on groups
                 concat string
                 concat (spiceline--separator face (or (caar rest) fill) side))
      (cl-loop for previous = fill then face
               for (face . string) in groups
               concat (spiceline--separator face previous side)
               concat string))))

(defun spiceline--border-color ()
  "Return the color of the border of the mode line, or nil for none."
  (when-let* ((option spiceline-border-color)
              (background (spiceline--color
                           (face-background (spiceline--face 'fill) nil t)))
              (color (spiceline--color
                      (cond ((stringp option) option)
                            ((eq option t) (face-foreground 'default nil t))
                            (t (face-foreground option nil t)))))
              (amount (if (eq option t)
                          (if (spiceline-active-p) 0.45 0.3)
                        (if (spiceline-active-p) 1 0.5))))
    (spiceline--cached (list background color amount)
      (spiceline--blend background color amount))))

(defun spiceline--add-border (string)
  "Return STRING with the border of the mode line, if there is one."
  (when-let* ((color (spiceline--border-color)))
    (add-face-text-property 0 (length string)
                            `(:box (:line-width 1 :color ,color))
                            nil string))
  string)

(defun spiceline--width (string)
  "Return the width of STRING in pixels when shown in the mode line."
  (let ((string (copy-sequence string)))
    (add-face-text-property 0 (length string)
                            (if (spiceline-active-p) 'mode-line-active
                              'mode-line-inactive)
                            t string)
    (string-pixel-width string)))

(defun spiceline--escape (string)
  "Double the percent signs in STRING, keeping its text properties."
  (replace-regexp-in-string "%" (lambda (match) (concat match match))
                            string t t))

(defun spiceline--render ()
  "Return the mode line of the selected window."
  (let* ((spiceline--active (mode-line-window-selected-p))
         (fill (spiceline--face 'fill))
         (available (- (window-pixel-width) (window-right-divider-width)))
         (drop spiceline-drop-order)
         (dropped nil)
         (rendered nil)
         (render (lambda (segment)
                   (unless (memq segment dropped)
                     (cdr (or (assoc segment rendered)
                              (car (push (cons segment
                                               (spiceline--render-segment
                                                segment))
                                         rendered)))))))
         left right space)
    (while (progn
             (setq left (concat (spiceline--strut
                                 (spiceline--face (or (caar spiceline-left)
                                                      'fill)))
                                (spiceline--side 'left spiceline-left render))
                   right (spiceline--side 'right spiceline-right render)
                   ;; Measured together, as a :box would count twice otherwise.
                   space (- available (spiceline--width
                                       (spiceline--add-border
                                        (concat left right)))))
             ;; Only segments that are shown are worth dropping.
             (while (and drop (not (cdr (assq (car drop) rendered))))
               (pop drop))
             (and (< space 0) drop))
      (push (pop drop) dropped))
    ;; The result is itself a mode line construct, where % is special.
    (spiceline--escape
     (spiceline--add-border
      (concat left
              (propertize " " 'face fill
                          'display `(space :width (,(max 0 space))))
              right)))))

;;;; Mode

(defconst spiceline--format '("%e" (:eval (spiceline--render)))
  "Value of `mode-line-format' when `spiceline-mode' is enabled.")

(defvar spiceline--saved-format nil
  "Value of `mode-line-format' before `spiceline-mode' was enabled.")

(defvar spiceline--timer nil
  "Timer that updates the clock and the battery.")

(defvar spiceline-mode)

(defun spiceline-refresh (&rest _)
  "Compute the colors of the mode line again and redraw it.
This happens by itself when a theme is loaded or an option customized.
Call it after changing options or faces in other ways."
  (interactive)
  (when (bound-and-true-p spiceline-mode)
    (clrhash spiceline--cache)
    (spiceline--derive-faces)
    (force-mode-line-update t)))

(defun spiceline--tick ()
  "Update what changes with time."
  (spiceline--update-battery)
  (force-mode-line-update t))

(defconst spiceline--hooks
  '((enable-theme-functions . spiceline-refresh)
    (disable-theme-functions . spiceline-refresh)
    (server-after-make-frame-hook . spiceline-refresh)
    (find-file-hook . spiceline--git-update)
    (after-save-hook . spiceline--git-update)
    (after-revert-hook . spiceline--git-update)
    (vc-checkin-hook . spiceline--git-update-visible)
    (magit-post-refresh-hook . spiceline--git-update-visible)
    (window-selection-change-functions . spiceline--git-window-change))
  "Hooks that are set while `spiceline-mode' is enabled.")

;;;###autoload
(define-minor-mode spiceline-mode
  "Toggle spiceline, a simple, good-looking mode line."
  :global t
  (when spiceline--timer
    (cancel-timer spiceline--timer)
    (setq spiceline--timer nil))
  (pcase-dolist (`(,hook . ,function) spiceline--hooks)
    (if spiceline-mode
        ;; Run late, after `vc-refresh-state' has set `vc-mode'.
        (add-hook hook function 90)
      (remove-hook hook function)))
  (cond
   (spiceline-mode
    (unless (eq (default-value 'mode-line-format) spiceline--format)
      (setq spiceline--saved-format (default-value 'mode-line-format)))
    (setq-default mode-line-format spiceline--format)
    (setq spiceline--timer (run-at-time t 60 #'spiceline--tick))
    (spiceline--update-battery)
    (spiceline--git-update-visible)
    (spiceline-refresh))
   (t
    (when (eq (default-value 'mode-line-format) spiceline--format)
      (setq-default mode-line-format spiceline--saved-format))))
  (force-mode-line-update t))

(provide 'spiceline)
;;; spiceline.el ends here
