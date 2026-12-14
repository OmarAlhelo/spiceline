# spiceline

A mode line for Emacs that looks like
[spaceline-all-the-icons](https://github.com/domtronn/spaceline-all-the-icons.el).

![spiceline in the selected window and in another one, with the catppuccin theme](images/screenshot.jpg)

- One file. The only dependency is
  [nerd-icons](https://github.com/rainstormstudio/nerd-icons.el); no powerline,
  spaceline or all-the-icons.
- Colors come from the current theme, and follow it when it changes.
- What is shown is a plain list. Segments that do not fit are hidden, in an
  order you choose.
- Uses what Emacs ships with: project, Flymake, Eglot, vc. Flycheck, lsp-mode,
  Magit, winum and multiple-cursors are picked up if you use them.
- Git runs in the background, never while drawing.
- A segment that fails shows `!name`, with the error in its tooltip, instead of
  blanking the whole mode line.

Requires Emacs 29.1 and a Nerd Font (`M-x nerd-icons-install-fonts`). It also
works in a terminal, if its font has the Powerline glyphs.

## Installation

On Emacs 30 or later:

```elisp
(use-package spiceline
  :vc (:url "https://github.com/OmarAlhelo/spiceline" :rev :newest)
  :config (spiceline-mode 1))
```

On Emacs 29, run `M-x package-vc-install` with that URL, and leave out `:vc`.
`nerd-icons` comes from [MELPA](https://melpa.org).

Remove other mode line packages first. `M-x spiceline-mode` turns it off and
brings the previous mode line back.

## Configuration

Everything is in `M-x customize-group RET spiceline`. In Lisp, use `:custom` or
`setopt`, which redraw right away; after a plain `setq`, call
`M-x spiceline-refresh`.

| Option | Default | |
| :-- | :-- | :-- |
| `spiceline-left`, `spiceline-right` | | the layout, see below |
| `spiceline-separator` | `slant` | `slant`, `arrow`, `round`, `wave` or `nil` |
| `spiceline-height` | `1.4` | in lines (float) or pixels (integer) |
| `spiceline-accent-color` | `warning` | a color, or a face to take it from |
| `spiceline-accent-function` | `nil` | picks the accent face for each buffer |
| `spiceline-border-color` | `nil` | a thin border: `t` for a color from the theme, a color or a face |
| `spiceline-icons` | `nil` | icons to use instead of the default ones |
| `spiceline-icon-scale` | `1.1` | size of icons relative to text |
| `spiceline-color-mode-icon` | `nil` | keep the color of the mode icon |
| `spiceline-show-path` | `t` | show the directory of the file |
| `spiceline-path-max-width` | `30` | abbreviate longer directories |
| `spiceline-diagnostics-style` | `counts` | or `summary`, as in "5 Issues" |
| `spiceline-time-format` | `"%H:%M"` | |
| `spiceline-drop-order` | | what to hide first in narrow windows |

![The separators: slant, arrow, round, wave and none](images/separators.jpg)

### Layout

Each side is a list of groups, `(ROLE [OPTION VALUE]... SEGMENT...)`. This is
the default:

```elisp
(setopt spiceline-left
        '((accent modified dedicated window-number buffer-size)
          (primary project mode-icon buffer-name)
          (accent :join "|" process position selection narrowed macro
                  multiple-cursors text-scale)
          (base :active-only t :join "·" vc git-sync git-diff diagnostics lsp)
          (fill :active-only t which-function))
        spiceline-right
        '((fill :active-only t misc)
          (base :active-only t buffer-position)
          (primary :join "|" remote time)))
```

The role is `accent`, `primary`, `base`, `fill` or any face. `:join` goes
between the segments and `:active-only t` hides the group in windows that are
not selected. Strings are shown as they are.

`hud` (a small bar that shows which part of the buffer is visible, as in the
screenshots), `battery` and `encoding` are also available. `which-function` needs
`which-function-mode`.

Options can be set buffer-locally, to give a mode its own layout:

```elisp
(add-hook 'magit-mode-hook
          (lambda ()
            (setq-local spiceline-left '((accent modified window-number)
                                         (primary project mode-icon)
                                         (base buffer-name)))))
```

### Your own segments

A segment returns a string, or `nil` to show nothing:

```elisp
(spiceline-define-segment word-count
  "Number of words, in text buffers."
  (when (derived-mode-p 'text-mode)
    (spiceline-button (concat (spiceline-icon "nf-md-text") " "
                              (number-to-string
                               (count-words (point-min) (point-max))))
                      "Words" #'count-words)))
```

Then add `word-count` to a group. `spiceline-icon` takes any Nerd Font icon,
`spiceline-button` adds a tooltip and a command to run on click, and
`spiceline-active-p` tells if the window is the selected one. Segments run on
every redisplay, so keep them fast.

### Colors and icons

```elisp
;; With catppuccin, use peach instead of yellow.
(setopt spiceline-accent-color 'font-lock-constant-face)

;; Change the accent in modified and read-only buffers.
(setopt spiceline-accent-function #'spiceline-accent-by-buffer-state)

;; Any face can be set; this wins over the colors from the theme.
(custom-set-faces '(spiceline-fill ((t :background "#1e2030"))))

;; Icons are names of Nerd Font icons, or any string. Only list the ones to
;; change: the names are in `spiceline--default-icons'.
(setopt spiceline-icons '((modified . "nf-md-circle")
                          (saved . "nf-md-circle_outline")))
```

Icons from other packages work too. This brings back the broken chain of
spaceline-all-the-icons, which newer Nerd Fonts replaced with a slashed one. It
needs the fonts from `M-x all-the-icons-install-fonts`:

```elisp
(use-package spiceline
  :custom
  (spiceline-icons
   `((saved    . ,(all-the-icons-faicon "link" :v-adjust 0.0))
     (modified . ,(all-the-icons-faicon "chain-broken" :v-adjust 0.0)))))
```

### Translucent frames

`alpha-background` does not apply to images, so the separators stand out in
translucent frames. On macOS, Emacs can be patched to fix that, as proposed in
[emacs-plus#1058](https://github.com/d12frosted/homebrew-emacs-plus/issues/1058).
spiceline needs no configuration to use the patch.

## Development

`make` byte-compiles and runs the tests. It looks for nerd-icons in
`~/.config/emacs/elpa`; use `make ELPA=...` for another place.

## License

GPL-3.0-or-later. The look is that of [spaceline-all-the-icons](https://github.com/domtronn/spaceline-all-the-icons.el), by Dominic
Charlesworth; the code was written from scratch.
