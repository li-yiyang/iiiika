;;;; ui-widgets.lisp --- Main UI logic of IIIIka web (WECL)

;; File:        ui-widgets.lisp
;; Description: Main UI logic of IIIIka web, migrated from jscl/main.lisp
;; Author:      凉凉
;; Maintainer:  凉凉
;; Copyright (c) 2025-2026, 凉凉, all rights reserved
;; URL:
;; Keywords:
;; Compatibility: WASM ECL (WECL)

;;; License
;;
;; this package is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published
;; by the Free Software Foundation, either version 3 of the License,
;; or (at your option) any later version.
;;
;; this package is distributed in the hope that it will be useful, but
;; WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
;; General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this package. If not, see <https://www.gnu.org/licenses/>.

(in-package :iiiika/web)

;;; ===================== IIIIka Layer ==========================
;; This wraps functions from IIIIka package.

(defparameter *user-defined-rule-list* ()
  "User defined rule list.

Within the list is

   char

Newest rules are at the front. ")

(defparameter *user-rules-storage-key* "iiiika-user-rules"
  "localStorage key for the persistent copy of user-defined rules.")

(defun save-user-rules-to-storage ()
  "Synchronize the current user-defined rules into localStorage."
  (js-storage-set *user-rules-storage-key* (user-rules-text)))

(defun update-rule (char rule)
  "Update rule and pushnew to `*user-defined-rule-list*'.
Return `T' if `rule' is valid, `NIL' if not.

Arguments:
+ `char' from character
+ `rule' a string
"
  (handler-case
      (progn
        (iiiika::define-rule char (array->list (iiiika:ikasu rule)) T)
        (pushnew char *user-defined-rule-list*)
        (save-user-rules-to-storage)
        T)
    (iiiika::invalid-rule (err)
      (print err))))

(defun update-ikasu (from-id to-id
                     &key
                       (fallback "???")
                       (editable NIL)
                       (tooltip  T))
  "Get original `from-id' <input> value and update `to-id' contents.

Arguments:
+ `from-id'  a HTML <input> obj
+ `to-id'    a HTML <div> or <span> obj
+ `fallback' a string for ikasu fallback value
+ `editable' if `T', can be clicked to defrule
+ `tooltip'  if `T', will add a tooltip for character
"
  (let* ((from  (get-elem-by-id from-id))
         (to    (get-elem-by-id to-id))
         (input (elem-value from)))
    (setf (inner-html to) "")
    (cond ((zerop (length input))
           (setf (inner-html to) fallback))

          (editable
            (map-white-char-only-once (char input)
              ;; for white space, just append SPACE
              (append-children to (create-elem "span" " "))
              ;; for normal char
              (if (iiiika::find-character char)
                  (let* ((char (string char))
                         (elem (create-elem "span" char)))
                    (attach-tooltip  elem char)
                    (append-children to   elem))
                  (multiple-value-bind (res err) (iiiika:ikasu-char char)
                    (let* ((res  (if err (string char) res))
                           (elem (create-elem "span" res)))
                      (add-css-class elem "editable")
                      (add-event (elem "click") (define-rule char))
                      (when err (add-css-class elem "unknown"))
                      (when tooltip
                        (if err
                            (attach-tooltip elem (getui err))
                            (attach-tooltip elem (string char))))
                      (append-children to elem))))))

          (tooltip
           (map-white-char-only-once (char input)
             ;; for white space, just append SPACE
             (let ((space (create-elem "span" " ")))
               (attach-tooltip  space (getui '(:normal :keyboard :space)))
               (append-children to space))
             ;; for normal char
             (multiple-value-bind (res err) (iiiika:ikasu-char char)
               (if err
                   ;; push unknown character as `ロ'
                   (let ((elem (create-elem "span" res)))
                     (attach-tooltip elem (getui err))
                     (append-children to elem))
                   ;; push mapped characters
                   (map-char (char res)
                     (let ((elem (create-elem "span" (string char))))
                       (multiple-value-bind (found cname)
                           (iiiika::find-character char)
                         (declare (ignore found))
                         (attach-tooltip elem (getui (list (first cname)
                                                           :keyboard
                                                           char)))
                         (append-children to elem))))))))
          (T
           ;; Just write plain ikasu string
           (setf (inner-html to) (iiiika:ikasu input))))))

;;; ===================== Widgets Utils =========================

(defparameter *widgets* ()
  "Stack of currently open widgets, top at the front.

A widget is hidden (not removed) while another widget is popped on top,
so closing the top widget restores the previous one.  Every id appears at
most once. ")

(defun widget-open-p (widget-id)
  (member widget-id *widgets* :test #'string=))

(defun show-widget (widget-id)
  "Popup widget with id, push widget-id to `*widgets*'. "
  (let ((current (first *widgets*)))
    (unless (equal current widget-id)
      (when current
        (hide-elem (get-elem-by-id current)))
      (setf *widgets* (cons widget-id
                            (remove widget-id *widgets* :test #'string=)))))
  (show-elem (get-elem-by-id "mask"))
  (show-elem (get-elem-by-id widget-id)))

(defun hide-widget (widget-id)
  "Hide widget with id.
If there is a previous widget on the stack, restore it;
otherwise hide the mask. "
  (setf *widgets* (remove widget-id *widgets* :test #'string=))
  (hide-elem (get-elem-by-id widget-id))
  (if *widgets*
      (show-widget (first *widgets*))
      (hide-elem (get-elem-by-id "mask"))))

;; Large JS-runtime HTML cache helpers

(defun apply-cached-html (key elem-id builder &optional force)
  "Apply cached HTML from the JS runtime to ELEM-ID.
If the cache entry is missing (or FORCE is true), build it with BUILDER,
store it once in the JS cache, and apply it."
  (if (and (not force)
           (string= (js-cache-apply-html key elem-id) "1"))
      T
      (let ((html (funcall builder)))
        (js-cache-set key html)
        (if (string= (js-cache-apply-html key elem-id) "1")
            T
            (progn
              (setf (inner-html (get-elem-by-id elem-id)) html)
              NIL)))))

(defun prewarm-cache-entry (key builder)
  (unless (string= (js-cache-has key) "1")
    (js-cache-set key (funcall builder))))

;; Keyboard

(defparameter *kbd-width* 8
  "Number of keyboard buttons for single line. ")

(defvar *keyboard-created* (make-hash-table :test #'equal)
  "Cache of created keyboard containers (by container/sets id pair).")

(defun append-input (input-id char &optional ikasu-id)
  "Append `input' HTML <input> value with `char'.
Return the appended input value.

Arguments:
+ `input' HTML <input> id
+ `char'  character to be appended
+ `ikasu-id' if provided, update the ikasu contents by `update-ikasu'
"
  (let ((input (get-elem-by-id input-id)))
    (setf (elem-value input) (concatenate 'string (elem-value input) (string char)))
    (when ikasu-id (update-ikasu input-id ikasu-id))))

(defun select-keyboard (kbd-sets-id kbd-stat-id kbd-container-id kbd-id)
  "Select `kbd-id' keyboard.
Disable all stat button in `kbd-sets-id' but `kbd-stat-id'. "
  (do-children (kbd-stat (get-elem-by-id kbd-sets-id))
    (remove-css-class kbd-stat "button-popuped"))
  (add-css-class (get-elem-by-id kbd-stat-id) "button-popuped")
  (do-children (kbd (get-elem-by-id kbd-container-id))
    (setf (elem-style-display kbd) "none"))
  (setf (elem-style-display (get-elem-by-id kbd-id)) "table"))

(defun toggle-keyboards (kbd-div-id stat-id &optional (hide NIL hide-p))
  "If `stat-id' has CSS style `button-popuped', hide `kbd-div-id';
or show `kbd-div-id' if not.
Return `T' for showing, `NIL' for hidding.

Arguments:
+ `hide' to force show/hide keyboards. "
  (let ((kbd  (get-elem-by-id kbd-div-id))
        (stat (get-elem-by-id stat-id)))
    (flet ((show ()
             (setf (elem-style-display kbd) "block")
             (add-css-class stat "button-popuped"))
           (hide ()
             (setf (elem-style-display kbd) "none")
             (remove-css-class stat "button-popuped")))
      (if hide-p
          (if hide (hide) (show))
          (if (has-css-class-p stat "button-popuped") (hide) (show))))))

(defun keyboard-markup (kbd-sets-id kbd-container-id)
  "Generate the HTML for keyboard set buttons and all keyboard tables in
one pass.  Returns two values: sets-html, tables-html."
  (let ((sets (with-output-to-string (out)
                (maphash
                 (lambda (stat-name char-set)
                   (declare (ignore char-set))
                   (let* ((name    (symbol-name stat-name))
                          (stat-id (concatenate 'string kbd-sets-id name))
                          (kbd-id  (concatenate 'string kbd-container-id name)))
                     (write-string "<button id=\"" out)
                     (write-html-escaped stat-id out)
                     (write-string "\" class=\"popup-button\" data-kbd-id=\"" out)
                     (write-html-escaped kbd-id out)
                     (write-string "\">" out)
                     (write-html-escaped (getui stat-name) out)
                     (write-string "</button>" out)))
                 iiiika::*character-sets*)))
        (tables (with-output-to-string (out)
                  (maphash
                   (lambda (stat-name char-set)
                     (let* ((bwd    (getf char-set :bwd))
                            (name   (symbol-name stat-name))
                            (kbd-id (concatenate 'string kbd-container-id name)))
                       (write-string "<table id=\"" out)
                       (write-html-escaped kbd-id out)
                       (write-string "\" class=\"popup-keyboard\" style=\"display:none\">" out)
                       (let ((count 0))
                         (write-string "<tr>" out)
                         (maphash
                          (lambda (char value)
                            (declare (ignore value))
                            (when (= count *kbd-width*)
                              (write-string "</tr><tr>" out)
                              (setf count 0))
                            (write-string "<td class=\"popup-button\" data-char=\"" out)
                            (write-html-escaped-char char out)
                            (write-string "\">" out)
                            (write-html-escaped-char char out)
                            (write-string "</td>" out)
                            (incf count))
                          bwd)
                         (write-string "</tr>" out))
                       (write-string "</table>" out)))
                   iiiika::*character-sets*))))
    (values sets tables)))

(defun keyboard-sets-cache-key (kbd-sets-id)
  (concatenate 'string "kbd-sets:" kbd-sets-id))

(defun keyboard-tables-cache-key (kbd-container-id)
  (concatenate 'string "kbd-tables:" kbd-container-id))

(defun create-keyboards (kbd-sets-id kbd-container-id input-id ikasu-id
                         &optional clear)
  "Create keyboard sets and keyboard tables for a popup.
Markup is built with innerHTML in one shot and interaction uses event
delegation on the containers (only two event listeners per popup). "
  (let ((key (list kbd-sets-id kbd-container-id)))
    (when (and (not clear) (gethash key *keyboard-created*))
      (return-from create-keyboards nil))
    (let ((kbd-sets      (get-elem-by-id kbd-sets-id))
          (kbd-container (get-elem-by-id kbd-container-id))
          (tables-html   nil))
      (apply-cached-html
       (keyboard-sets-cache-key kbd-sets-id) kbd-sets-id
       (lambda ()
         (multiple-value-bind (sets tables)
             (keyboard-markup kbd-sets-id kbd-container-id)
           (setf tables-html tables)
           sets))
       clear)
      (apply-cached-html
       (keyboard-tables-cache-key kbd-container-id) kbd-container-id
       (lambda ()
         (or tables-html
             (multiple-value-bind (sets tables)
                 (keyboard-markup kbd-sets-id kbd-container-id)
               (declare (ignore sets))
               tables)))
       clear)
      (add-event-listener
       kbd-sets "click"
       (lambda (event)
         (let* ((target  (event-target event))
                (stat-id (elem-id target))
                (kbd-id  (elem-attribute-string target "data-kbd-id")))
           (unless (or (string= kbd-id "null")
                       (zerop (length stat-id)))
             (select-keyboard kbd-sets-id stat-id kbd-container-id kbd-id)))))
      (add-event-listener
       kbd-container "click"
       (lambda (event)
         (let* ((target   (event-target event))
                (char-str (elem-attribute-string target "data-char")))
           (unless (string= char-str "null")
             (append-input input-id (aref char-str 0) ikasu-id)))))
      (setf (gethash key *keyboard-created*) t)
      (select-keyboard kbd-sets-id
                       (format NIL "~AHIRAGANA" kbd-sets-id)
                       kbd-container-id
                       (format NIL "~AHIRAGANA" kbd-container-id)))))

;;; ========================== Widgets =========================

;; Alert

(defun alert (content &key
                        (title  (getui :alert-title))
                        (button (getui :confirm)))
  "Popup alert. "
  (setf (text (get-elem-by-id "alert-title"))   title)
  (setf (text (get-elem-by-id "alert-content")) content)
  (setf (text (get-elem-by-id "alert-button"))  button)
  (show-widget "alert"))

;; Byname Select

(defvar *byname-html-cache* (make-hash-table :test #'equal)
  "Cache of rendered byname <li> HTML, keyed by (language . type).")

(defvar *byname-select-type* :adj
  "Current byname-select type: :adj or :noun.")

(defun byname-tags (type)
  (aref (or (gethash *language* *byname*)
            (gethash *default-language* *byname*))
        (if (eq type :adj) 0 1)))

(defun byname-list-html (type)
  "Return cached <li> markup for byname list of `type'."
  (let ((key (cons *language* type)))
    (or (gethash key *byname-html-cache*)
        (let ((tags (byname-tags type)))
          (setf (gethash key *byname-html-cache*)
                (with-output-to-string (out)
                  (dotimes (i (length tags))
                    (write-string "<li data-index=\"" out)
                    (write-uint i out)
                    (write-string "\">" out)
                    (write-html-escaped (aref tags i) out)
                    (write-string "</li>" out))))))))

(defun byname-cache-key (type)
  (concatenate 'string "byname:"
               (symbol-name *language*) ":"
               (symbol-name type)))

(defun select-byname-by-index (index)
  (let* ((type    *byname-select-type*)
         (tags    (byname-tags type))
         (byname  (aref tags (mod index (length tags))))
         (target  (get-elem-by-id (if (eq type :adj)
                                      "byname-adj"
                                      "byname-noun"))))
    (setf (text target) byname)
    (hide-widget "byname-select")))

(defun init-byname-select ()
  "Install the single delegated click listener for byname selection."
  (add-event-listener
   (get-elem-by-id "byname-select-list") "click"
   (lambda (event)
     (let ((index-str (elem-attribute-string (event-target event)
                                             "data-index")))
       (unless (string= index-str "null")
         (select-byname-by-index (parse-integer index-str)))))))

(defun byname-select (type)
  "Popup byname-select. "
  (setf *byname-select-type* type)
  (setf (text (get-elem-by-id "byname-select-title"))
        (getui (list :byname type)))
  (setf (text (get-elem-by-id "byname-select-message"))
        (getui (list :click :to :choose :byname type)))
  (apply-cached-html (byname-cache-key type)
                     "byname-select-list"
                     (lambda () (byname-list-html type)))
  (show-widget "byname-select"))

;; Query Name:

(defun query-name ()
  "Like `query' but popup `query-name' widget.

The input name will be checked and goes to `query-name-message'
while input, if fails, will goes like color red. "
  (create-keyboards "query-name-sets" "query-name-kbd-container"
                    "query-name-input" "query-name-message")
  (setf (text (get-elem-by-id "query-name-title")) (getui :usage))
  (let ((input   (get-elem-by-id "query-name-input"))
        (message (get-elem-by-id "query-name-message"))
        (keybd   (get-elem-by-id "query-name-kbd"))
        (confirm (get-elem-by-id "query-name-confirm"))
        (cancel  (get-elem-by-id "query-name-cancel")))
    (setf (inner-html message)      "↓↓↓")
    (setf (elem-value input)        "")
    (setf (elem-placeholder input)  (getui :name))
    (setf (text confirm) (getui :confirm))
    (setf (text keybd)   (getui :keyboard))
    (setf (text cancel)  (getui :cancel)))
  (toggle-keyboards "query-name-keyboard" "query-name-kbd" T)
  (show-widget "query-name"))

;; Define Rule:

(defparameter *define-rule-stack* ()
  "Store currently editing char. ")

(defun define-rule (char &optional rule)
  "Popup define-rule widget for `char'. "
  (create-keyboards "defrule-sets" "defrule-kbd-container"
                    "defrule-input" "defrule-to")
  (let ((input   (get-elem-by-id "defrule-input"))
        (from    (get-elem-by-id "defrule-from"))
        (to      (get-elem-by-id "defrule-to"))
        (kbd     (get-elem-by-id "defrule-kbd"))
        (confirm (get-elem-by-id "defrule-confirm"))
        (cancel  (get-elem-by-id "defrule-cancel")))
    (multiple-value-bind (res err) (iiiika:ikasu-char char)
      ;; save calling stack
      (unless (endp *define-rule-stack*)
        ;; if current `*define-rule-stack*' is not empty,
        ;; push current rule into `*define-rule-stack*'.
        (let ((prev (first (pop *define-rule-stack*))))
          (push (list prev (elem-value input)) *define-rule-stack*)))
      (push (list char (if err (or rule "") res)) *define-rule-stack*)

      ;; init calling frame
      (setf (text from)               (string char))
      (cond (err
             (setf (inner-html to)     "ロ")
             (setf (elem-value input)  (or rule "")))
            (T
             (setf (inner-html to)     res)
             (setf (elem-value input)  (or rule res)))))

    ;; update-ikasu
    (update-ikasu "defrule-input" "defrule-to"
                  :fallback "ロ"
                  :editable T
                  :tooltip  T)

    ;; normal cleanup
    (setf (elem-placeholder input) (getui (list :input char :rule)))
    (setf (text confirm)            (getui :confirm))
    (setf (text kbd)                (getui :keyboard))
    (setf (text cancel)             (getui :cancel)))
  ;; by default show keyboard
  (toggle-keyboards "defrule-keyboard" "defrule-kbd" T)
  (show-widget "defrule"))

(defun close-define-rule (&optional (abort NIL))
  "Try to close define-rule widget.
If `*define-rule-stack*' is empty, close;
or if not empty, show new. "
  (if abort
      (setf *define-rule-stack* ())
      (pop *define-rule-stack*))
  (if *define-rule-stack*
      (let ((prev (pop *define-rule-stack*)))
        (apply #'define-rule prev))
      (hide-widget "defrule")))

;; Utils

(defun show-utils ()
  "Popup utils widgets. "
  (setf (text (get-elem-by-id "utils-about")) (getui :about-msg))
  (setf (text (get-elem-by-id "utils-dump"))  (getui '(:dump :rule)))
  (setf (text (get-elem-by-id "utils-load"))  (getui '(:load :rule)))
  (setf (text (get-elem-by-id "utils-repo"))  (getui '("Github" :repo)))
  (setf (text (get-elem-by-id "utils-close")) (getui :cancel))
  (show-widget "utils"))

(defun close-current-widget ()
  "Close the current top popup (used by clicking the background mask)."
  (let ((top (first *widgets*)))
    (cond
      ((null top) NIL)
      ((string= top "query-name")
       (toggle-keyboards "query-name-keyboard" "query-name-kbd" T)
       (hide-widget "query-name"))
      ((string= top "defrule")
       (close-define-rule))
      ((string= top "byname-select")
       (hide-widget "byname-select"))
      (T
       (hide-widget top)))))

(defun prewarm-byname-cache (type)
  (let ((key (byname-cache-key type)))
    (prewarm-cache-entry key (lambda () (byname-list-html type)))))

(defun prewarm-keyboard-cache (kbd-sets-id kbd-container-id)
  (prewarm-cache-entry
   (keyboard-sets-cache-key kbd-sets-id)
   (lambda ()
     (multiple-value-bind (sets tables)
         (keyboard-markup kbd-sets-id kbd-container-id)
       (declare (ignore tables))
       sets)))
  (prewarm-cache-entry
   (keyboard-tables-cache-key kbd-container-id)
   (lambda ()
     (multiple-value-bind (sets tables)
         (keyboard-markup kbd-sets-id kbd-container-id)
       (declare (ignore sets))
       tables))))

(defun prewarm-large-caches-async ()
  "Fill the JS-runtime caches in chained idle slices after the page loads.
Only scheduling happens inside MAIN; each prewarm task runs later in the
browser's idle callback so it never blocks page initialization."
  (labels ((schedule-chain (tasks)
             (when tasks
               (js-idle-callback
                (lambda-js-callback :undefined ()
                  (funcall (first tasks))
                  (schedule-chain (rest tasks)))))))
    (schedule-chain
     (list
      (lambda () (prewarm-byname-cache :adj))
      (lambda () (prewarm-byname-cache :noun))
      (lambda () (prewarm-keyboard-cache
                  "query-name-sets" "query-name-kbd-container"))
      (lambda () (prewarm-keyboard-cache
                  "defrule-sets" "defrule-kbd-container"))))))

;; Rule Export / Import

(defun write-rule-from (from stream)
  (etypecase from
    (character (prin1 (string from) stream))
    (keyword   (prin1 from stream))))

(defun write-rule-to-elem (elem stream)
  (etypecase elem
    (character (prin1 (string elem) stream))
    (keyword   (prin1 elem stream))
    (list
     (write-char #\( stream)
     (loop for (item . more) on elem
           do (write-rule-to-elem item stream)
              (when more (write-char #\Space stream)))
     (write-char #\) stream))))

(defun user-rules-text ()
  "Return user-defined rules formatted as one `defrule*' form."
  (with-output-to-string (stream)
    (write-string "(defrule*" stream)
    (dolist (from (reverse *user-defined-rule-list*))
      (let ((to (gethash from iiiika::*rule-table*)))
        (when to
          (write-char #\Newline stream)
          (write-string "  (" stream)
          (write-rule-from from stream)
          (dolist (elem to)
            (write-char #\Space stream)
            (write-rule-to-elem elem stream))
          (write-char #\) stream))))
    (write-char #\Newline stream)
    (write-char #\) stream)))

(defun export-rules ()
  "Download current user-defined rules as a text file."
  (download-text-file "iiiika-user-rules.lisp" (user-rules-text)))

(defun defrule-form-p (form)
  (and (consp form)
       (symbolp (first form))
       (eq (symbol-package (first form)) (find-package :iiiika))
       (member (symbol-name (first form))
               '("DEFRULE" "DEFRULE*")
               :test #'string=)))

(defun read-rule-forms (text)
  (with-input-from-string (stream text)
    (let ((*package* (find-package :iiiika))
          (*read-eval* NIL)
          (forms '()))
      (loop for form = (read stream NIL :eof)
            until (eq form :eof)
            do (push form forms))
      (nreverse forms))))

(defun record-imported-rule (from)
  (typecase from
    (character (pushnew from *user-defined-rule-list*))
    (keyword   (pushnew from *user-defined-rule-list*))
    (string    (when (plusp (length from))
                 (pushnew (aref from 0) *user-defined-rule-list*)))))

(defun record-imported-form (form)
  (let ((head (symbol-name (first form))))
    (cond
      ((string= head "DEFRULE*")
       (dolist (binding (rest form))
         (when (consp binding)
           (let ((from (first binding)))
             (if (listp from)
                 (dolist (fr from) (record-imported-rule fr))
                 (record-imported-rule from))))))
      ((string= head "DEFRULE")
       (let ((from (second form)))
         (if (listp from)
             (dolist (fr from) (record-imported-rule fr))
             (record-imported-rule from)))))))

(defun import-rules-from-text (text &key (refresh-ui T))
  "Read and evaluate `defrule' / `defrule*' forms from `text'.
Return the number of evaluated forms."
  (let ((forms (read-rule-forms text))
        (count 0))
    (dolist (form forms)
      (unless (defrule-form-p form)
        (error "Unsupported rule form: ~S" form))
      (let ((*package* (find-package :iiiika)))
        (eval form))
      (record-imported-form form)
      (incf count))
    (when refresh-ui
      (update-ikasu "query-name-input" "query-name-message"
                    :fallback "..."
                    :editable T
                    :tooltip  T))
    count))

(defun load-user-rules-from-storage ()
  "Load persisted user-defined rules from localStorage at startup."
  (let ((text (js-storage-get *user-rules-storage-key*)))
    (when (and (stringp text) (plusp (length text)))
      (handler-case
          (import-rules-from-text text :refresh-ui NIL)
        (error () NIL)))))

(defun import-rules-from-file-event (event)
  (let* ((input (event-target event))
         (files (elem-files input))
         (n     (collection-length files)))
    (when (plusp n)
      (let ((file   (collection-item files 0))
            (reader (make-file-reader)))
        (add-event-listener
         reader "load"
         (lambda (ev)
           (declare (ignore ev))
           (handler-case
               (let ((count (import-rules-from-text
                             (file-reader-result reader))))
                 (save-user-rules-to-storage)
                 (alert (format NIL "~A: ~D"
                                (getui :rule-imported) count)))
             (error (err)
               (alert (format NIL "~A: ~A"
                              (getui :rule-import-failed) err))))))
        (file-reader-read-as-text reader file)))
    (setf (elem-value input) "")))

;; Banner Background

(defun random-pick (list)
  "Pick a random element from `list'. "
  (when list
    (nth (random (length list)) list)))

(defun random-pick-except (list exclude)
  "Pick a random element from `list' different from `exclude'."
  (let ((len (length list)))
    (cond ((zerop len) nil)
          ((= len 1) (first list))
          (T
           (loop
             (let ((item (nth (random len) list)))
               (unless (string= item exclude)
                 (return item))))))))

(defvar *banner-click-seq* 0
  "Sequence token used to distinguish single click from double click.")

(defun update-banner-background (&optional banner)
  "Get random banner background. "
  (setf (elem-src (get-elem-by-id "banner-background"))
        (format NIL "img/banner/~A"
                (or banner (js-random-banner "")))))

(defun handle-banner-click (event)
  "Single click updates the background after the double-click window."
  (when (= (wecl/dom:|detail| event) 1)
    (let ((token (incf *banner-click-seq*)))
      (set-time-out 200
        (lambda ()
          (when (= token *banner-click-seq*)
            (update-banner-background)))))))

(defun handle-banner-dblclick (event)
  "Double click copies the current banner state and animates the copy."
  (declare (ignore event))
  (incf *banner-click-seq*)
  (animate-banner-copy))

;; Badge

(defun url-filename (url)
  (let ((pos (position #\/ url :from-end t)))
    (if pos (subseq url (1+ pos)) url)))

(defun update-badge-random (img-id)
  "Randomly switch badge image `img-id' to another badge."
  (let* ((img (get-elem-by-id img-id))
         (current (url-filename (elem-src img)))
         (next (js-random-badge current)))
    (when (and (stringp next) (plusp (length next)))
      (setf (elem-src img) (format NIL "img/badge/~A" next)))))

;;; ========================== Main ==========================

(defun update-byname-adj (&optional event)
  (if (and event (= (wecl/dom:|detail| event) 2))
      (byname-select :adj)
      (setf (text (get-elem-by-id "byname-adj"))  (get-byname-adj))))

(defun update-byname-noun (&optional event)
  (if (and event (= (wecl/dom:|detail| event) 2))
      (byname-select :noun)
      (setf (text (get-elem-by-id "byname-noun")) (get-byname-noun))))

(defun dispatch-click-event (event)
  "Single delegated click handler for all static interactive elements."
  (let ((id (event-target-id event)))
    (cond
      ((string= id "name") (query-name))
      ((string= id "byname-adj") (update-byname-adj event))
      ((string= id "byname-noun") (update-byname-noun event))
      ((string= id "banner-background") (handle-banner-click event))
      ((string= id "badge-1") (update-badge-random "badge-1"))
      ((string= id "badge-2") (update-badge-random "badge-2"))
      ((string= id "badge-3") (update-badge-random "badge-3"))
      ((string= id "byname-select-cancel") (hide-widget "byname-select"))
      ((string= id "byname-select-add")
       (alert (getui '(:sorry :load :byname :*-is-working))))
      ((string= id "query-name-kbd")
       (toggle-keyboards "query-name-keyboard" "query-name-kbd"))
      ((string= id "query-name-cancel")
       (toggle-keyboards "query-name-keyboard" "query-name-kbd" T)
       (hide-widget "query-name"))
      ((string= id "query-name-confirm")
       (update-ikasu "query-name-input" "name"
                     :fallback "CLICK ME"
                     :editable NIL
                     :tooltip  T)
       (toggle-keyboards "query-name-keyboard" "query-name-kbd" T)
       (hide-widget "query-name"))
      ((string= id "defrule-kbd")
       (toggle-keyboards "defrule-keyboard" "defrule-kbd"))
      ((string= id "defrule-cancel") (close-define-rule))
      ((string= id "defrule-confirm")
       (update-rule (aref (text (get-elem-by-id "defrule-from")) 0)
                    (text (get-elem-by-id "defrule-to")))
       (update-ikasu "query-name-input" "query-name-message"
                     :fallback "..."
                     :editable T
                     :tooltip  T)
       (close-define-rule))
      ((string= id "alert-button") (hide-widget "alert"))
      ((string= id "iiiika") (show-utils))
      ((string= id "utils-dump") (export-rules))
      ((string= id "utils-load") (elem-click (get-elem-by-id "rules-import-input")))
      ((string= id "utils-close") (hide-widget "utils"))
      ((string= id "mask") (close-current-widget))
      ((or (string= id "utils-title") (string= id "utils-repo"))
       (alert (getui '(:sorry :badge :*-is-working)))))))

(defun dispatch-dblclick-event (event)
  (when (string= (event-target-id event) "banner-background")
    (handle-banner-dblclick event)))

(defun dispatch-input-event (event)
  (let ((id (event-target-id event)))
    (cond
      ((string= id "query-name-input")
       (update-ikasu "query-name-input" "query-name-message"
                     :fallback "..."
                     :editable T
                     :tooltip  T))
      ((string= id "defrule-input")
       (update-ikasu "defrule-input" "defrule-to"
                     :fallback "ロ"
                     :editable T
                     :tooltip  T)))))

(defun dispatch-change-event (event)
  (when (string= (event-target-id event) "rules-import-input")
    (import-rules-from-file-event event)))

(defun main ()
  "Bind all events to front-end UI.

Static controls use one delegated click/input/change/dblclick listener on
the document instead of dozens of individual JS wrapper callbacks, keeping
initialization fast.  Dynamic widgets (keyboard, byname list) keep their
container-level delegated listeners."
  ;; initial byname display
  (update-byname-adj)
  (update-byname-noun)
  (init-byname-select)

  ;; delegated event listeners
  (add-event-listener [document] "click"    #'dispatch-click-event)
  (add-event-listener [document] "dblclick" #'dispatch-dblclick-event)
  (add-event-listener [document] "input"    #'dispatch-input-event)
  (add-event-listener [document] "change"   #'dispatch-change-event)

  ;; Fill large-data caches in the JS runtime after loading.
  (prewarm-large-caches-async)

  ;; Restore persisted user-defined rules from localStorage.
  (load-user-rules-from-storage)

  ;; Finish Loading
  (setf (inner-html (get-elem-by-id "name")) "CLICK ME"))

(on-dom-ready #'main)

;;;; ui-widgets.lisp ends here
