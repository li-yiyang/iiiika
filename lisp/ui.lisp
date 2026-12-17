;;;; ui.lisp ---- IIIIka/Web UI widgets and logics

;; File:        ui.lisp
;; Description: IIIIka/Web UI widgets and logics (WECL js-layer)
;; Author:      凉凉
;; Maintainer:  凉凉
;; Copyright (c) 2026, 凉凉, all rights reserved
;; Created: 2026-12-01 18:14
;; Version: 0.0.1
;; Last-Updated: 2026-12-17 00:00
;;           By: 凉凉
;; URL:
;; Keywords:
;; Compatibility: WASM ECL (WECL)
;;
;;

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

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defpackage :iiiika/web
    (:use :cl :wecl/impl)
    (:export
     #:*default-language*
     #:*language*
     #:deftranslation
     #:define-byname-adj
     #:define-byname-noun
     #:getui
     #:get-byname
     #:get-byname-adj
     #:get-byname-noun
     #:main
     #:update-rule
     #:update-ikasu)))

(in-package :iiiika/web)

;;; WECL workaround: WECL's JS-CALL bridge expects the generated JS source
;;; to be a base-string (ASCII).  `sanitize-string' only escapes a few
;;; characters and leaves non-ASCII source characters in the JS string,
;;; which makes ECL signal a type error whenever UI text contains Chinese.
;;; Replacing it with a version that emits \uXXXX escapes keeps generated
;;; JS source ASCII while preserving the actual text value at runtime.
(defun write-js-unicode-escape (code stream)
  (let ((hex "0123456789ABCDEF"))
    (write-string "\\u" stream)
    (write-char (char hex (ldb (byte 4 12) code)) stream)
    (write-char (char hex (ldb (byte 4 8) code)) stream)
    (write-char (char hex (ldb (byte 4 4) code)) stream)
    (write-char (char hex (ldb (byte 4 0) code)) stream)))

(defun js-write-string (string stream)
  "Write `string' as a JavaScript string literal.
  ASCII-safe runs are copied with WRITE-STRING, while non-ASCII and
  control characters are Unicode-escaped so the generated JS source
  stays a base-string (required by WECL's JS-CALL bridge).

  Note: use DO/TAGBODY instead of LOOP here.  ECL's LOOP implementation
  is dramatically slower under WECL bytecodes for hot character loops."
  (write-char #\' stream)
  (let ((i 0)
        (len (length string)))
    (do ()
        ((>= i len))
      (let ((start i))
        ;; Copy a run of safe ASCII characters in one go.
        (do ((done NIL))
            (done)
          (if (>= i len)
              (setf done T)
              (let* ((char (char string i))
                     (code (char-code char)))
                (if (and (>= code 32)
                         (< code 127)
                         (/= code 39)  ; '
                         (/= code 92)) ; backslash
                    (incf i)
                    (setf done T)))))
        (when (< start i)
          (write-string string stream :start start :end i))
        (when (< i len)
          (let* ((char (char string i))
                 (code (char-code char)))
            (cond
              ((= code 10) (write-string "\\n" stream))
              ((= code 13) (write-string "\\r" stream))
              ((= code 9)  (write-string "\\t" stream))
              ((= code 39) (write-string "\\'" stream))
              ((= code 92) (write-string "\\\\" stream))
              ((< code #x10000)
               (write-js-unicode-escape code stream))
              (T
               (let ((code (- code #x10000)))
                 (write-js-unicode-escape (+ #xD800 (ash code -10)) stream)
                 (write-js-unicode-escape (+ #xDC00 (logand code #x3ff)) stream))))
            (incf i))))))
  (write-char #\' stream))

(defun js-string (string)
  (with-output-to-string (stream)
    (js-write-string string stream)))

;; Rebind WECL's internal sanitizer used by `call-js-arg :string'.
;; Also make JS string reads default to an empty string instead of NIL:
;; WECL's C bridge returns a NULL pointer for `""', and `js-load-str'
;; turns that into NIL (which breaks e.g. "~A" on empty input values).
(eval-when (:load-toplevel :execute)
  (setf (fdefinition (find-symbol "SANITIZE-STRING" :wecl/impl))
        (fdefinition 'js-string))
  (let* ((symbol (or (find-symbol "JS-LOAD-STR" :wecl/js)
                     (find-symbol "JS-LOAD-STR" :wecl/impl)))
         (original (and symbol (fdefinition symbol))))
    (when original
      (setf (fdefinition symbol)
            (lambda (arg)
              (or (funcall original arg) ""))))))

(defun js-like-case (string)
  "Turn a-like-string to aLikeString. "
  (declare (type string string))
  (with-output-to-string (js-like)
    (let ((break-p NIL))
      (map NIL
           (lambda (char)
             (cond ((char= #\- char) (setf break-p T))
                   (break-p
                    (write-char (char-upcase char) js-like)
                    (setf break-p NIL))
                   (T (write-char (char-downcase char) js-like))))
           string))))

(defun gethash* (hash-table &rest keys)
  "Get nested `hash-table' value by unpacking the `keys'. "
  (if (endp keys)
      hash-table
      (when (hash-table-p hash-table)
        (apply #'gethash* (gethash (first keys) hash-table) (rest keys)))))

(defun list->array (list)
  (map 'vector #'identity list))

(defun array->list (array)
  (map 'list #'identity array))

(defmacro map-char ((char string) &body body)
  "Iter all `char' in `string'. "
  `(map NIL (lambda (,char) ,@body) ,string))

(defmacro map-white-char-only-once ((char string) whitespace-do &body normal-do)
  "Iter all `char' in `string' and only do once for whitespace. "
  (let ((flag (gensym "WHITESPACE")))
    `(let ((,flag NIL))
       (map NIL (lambda (,char)
                  (cond ((or (char= ,char #\Newline)
                             (char= ,char #\Space))
                         (unless ,flag
                           (setf ,flag T)
                           ,whitespace-do))
                        (T
                         (setf ,flag NIL)
                         ,@normal-do)))
            ,string))))

;;; WECL JS/DOM bindings used by the js-layer
;;;
;;; Note: WECL/IMPLEMENTATION provides typed JS-FFI macros.  JS objects
;;; are represented as js-ref wrappers; using raw `js-call*` with Lisp
;;; object arguments is not safe because js-refs and strings must be
;;; converted (and escaped) by the typed argument coercion code.

(define-js-getter (document-ready-state :js-expr "readyState" :type :string)
  ((self :js-ref)))

(define-js-function (js-set-timeout :js-expr "setTimeout" :type :fixnum)
  ((fn :js-ref) (delay :fixnum)))

(define-js-accessor (elem-value :js-expr "value" :type :string)
  ((self :js-ref) (value :string)))

(define-js-accessor (elem-placeholder :js-expr "placeholder" :type :string)
  ((self :js-ref) (value :string)))

(define-js-accessor (elem-src :js-expr "src" :type :string)
  ((self :js-ref) (value :string)))

(define-js-accessor (elem-id :js-expr "id" :type :string)
  ((self :js-ref) (value :string)))

(define-js-accessor (elem-style-display :js-expr "style.display" :type :string)
  ((self :js-ref) (value :string)))

(define-js-getter (elem-class-list :js-expr "classList" :type :js-ref)
  ((self :js-ref)))

(define-js-method (class-list-add :js-expr "add" :type :null)
  ((self :js-ref) (token :string)))

(define-js-method (class-list-remove :js-expr "remove" :type :null)
  ((self :js-ref) (token :string)))

(define-js-script (class-list-contains-string
                   :js-expr "String(~a.contains(~a))" :type :string)
  ((self :js-ref) (token :string)))

(define-js-getter (collection-length :js-expr "length" :type :fixnum)
  ((self :js-ref)))

(define-js-script (collection-item :js-expr "~a[~a]" :type :js-ref)
  ((self :js-ref) (index :fixnum)))

(define-js-getter (event-target :js-expr "target" :type :js-ref)
  ((self :js-ref)))

(define-js-function (event-target-id :js-expr "wecl_event_target_id" :type :string)
  ((event :js-ref)))

(define-js-script (elem-attribute-string
                   :js-expr "String(~a.getAttribute(~a))" :type :string)
  ((self :js-ref) (name :string)))

(define-js-method (elem-click :js-expr "click" :type :null)
  ((self :js-ref)))

(define-js-getter (elem-files :js-expr "files" :type :js-ref)
  ((self :js-ref)))

(define-js-script (make-file-reader :js-expr "new FileReader()" :type :js-ref)
  ())

(define-js-method (file-reader-read-as-text :js-expr "readAsText" :type :null)
  ((self :js-ref) (file :js-ref)))

(define-js-getter (file-reader-result :js-expr "result" :type :string)
  ((self :js-ref)))

(define-js-script (js-object-url-from-text
                   :js-expr "URL.createObjectURL(new Blob([~a], {type: 'text/plain;charset=utf-8'}))"
                   :type :string)
  ((text :string)))

(define-js-script (js-revoke-object-url
                   :js-expr "URL.revokeObjectURL(~a)" :type :null)
  ((url :string)))

(define-js-script (animate-banner-copy
                   :js-expr "wecl_animate_banner_copy()" :type :null)
  ())

(define-js-script (js-cache-set
                   :js-expr "wecl_cache_set(~a, ~a)" :type :null)
  ((key :string) (value :string)))

(define-js-script (js-cache-has
                   :js-expr "String(wecl_cache_has(~a))" :type :string)
  ((key :string)))

(define-js-script (js-cache-apply-html
                   :js-expr "String(wecl_cache_apply_html(~a, ~a))" :type :string)
  ((key :string) (elem-id :string)))

(define-js-function (js-idle-callback :js-expr "wecl_idle_callback" :type :null)
  ((callback :js-ref)))

(define-js-function (js-storage-get :js-expr "wecl_storage_get" :type :string)
  ((key :string)))

(define-js-function (js-storage-set :js-expr "wecl_storage_set" :type :null)
  ((key :string) (value :string)))

(define-js-function (js-random-banner :js-expr "wecl_random_banner" :type :string)
  ((exclude :string)))

(define-js-function (js-random-badge :js-expr "wecl_random_badge" :type :string)
  ((exclude :string)))

(define-js-function (js-on-boot-ready :js-expr "wecl_on_boot_ready" :type :null)
  ((callback :js-ref)))

;;; High-level JS/DOM wrappers

(defun text (elem)
  "Get `elem' text by innerText. "
  (or (wecl/dom:|innerText| elem) ""))

(defun (setf text) (value elem)
  (setf (wecl/dom:|innerText| elem) (if (stringp value)
                                        value
                                        (format NIL "~A" value))))

(defun inner-html (elem)
  "Get `elem' inner HTML by innerHTML. "
  (or (wecl/dom:|innerHTML| elem) ""))

(defvar *js-literal-cache* (make-hash-table :test #'eq)
  "Small cache of pre-escaped JS string literals for large innerHTML values.")

(defun js-literal-cached (string)
  (or (gethash string *js-literal-cache*)
      (progn
        (when (> (hash-table-count *js-literal-cache*) 16)
          (clrhash *js-literal-cache*))
        (setf (gethash string *js-literal-cache*) (js-string string)))))

(defun (setf inner-html) (value elem)
  (let ((value (if (stringp value)
                   value
                   (format NIL "~A" value))))
    ;; For large markup (e.g. the byname list), avoid the repeated cost of
    ;; sanitizing the whole string on every popup open.  Build the JS
    ;; expression directly using a cached, ASCII-safe literal.
    (if (and (> (length value) 1024)
             (find-package :wecl/js))
        (let* ((literal (js-literal-cached value))
               (prefix  (wecl/impl::call-js-arg elem :js-ref))
               (expr    (concatenate 'string
                                     "try { "
                                     prefix
                                     ".innerHTML = "
                                     literal
                                     " } catch (error) { console.log(error); }")))
          (wecl/js:js-call expr)
          value)
        (setf (wecl/dom:|innerHTML| elem) value))))

(defun write-html-escaped (string stream)
  "Write `string' to `stream' escaping HTML special characters."
  (let ((start 0)
        (len (length string)))
    (dotimes (i len)
      (let ((replacement
             (case (char string i)
               (#\& "&amp;")
               (#\< "&lt;")
               (#\> "&gt;")
               (#\" "&quot;")
               (#\' "&#39;")
               (T nil))))
        (when replacement
          (when (< start i)
            (write-string string stream :start start :end i))
          (write-string replacement stream)
          (setf start (1+ i)))))
    (when (< start len)
      (write-string string stream :start start :end len))))

(defun write-html-escaped-char (char stream)
  (case char
    (#\& (write-string "&amp;" stream))
    (#\< (write-string "&lt;" stream))
    (#\> (write-string "&gt;" stream))
    (#\" (write-string "&quot;" stream))
    (#\' (write-string "&#39;" stream))
    (T   (write-char char stream))))

(defun html-escape (string)
  "Escape `string' for safe insertion into HTML text/attribute value."
  (with-output-to-string (stream)
    (write-html-escaped string stream)))

(defun write-uint (number stream)
  "Write a non-negative small integer without FORMAT overhead."
  (if (< number 10)
      (write-char (code-char (+ 48 number)) stream)
      (progn
        (write-uint (floor number 10) stream)
        (write-char (code-char (+ 48 (mod number 10))) stream))))

(defun link-element-to-parent (elem)
  "Append `elem' to body temporarily for click/download triggering."
  (append-children (wecl/dom:|body| [document]) elem))

(defun download-text-file (filename content)
  "Download TEXT CONTENT as a text file named FILENAME."
  (let* ((url (js-object-url-from-text content))
         (anchor (wecl/dom:|createElement| [document] "a")))
    (wecl/dom:|setAttribute| anchor "href" url)
    (wecl/dom:|setAttribute| anchor "download" filename)
    (setf (elem-style-display anchor) "none")
    (link-element-to-parent anchor)
    (elem-click anchor)
    (js-set-timeout
     (lambda-js-callback :undefined ()
       (js-revoke-object-url url)
       (wecl/dom:|removeChild| (wecl/dom:|body| [document]) anchor))
     1000)))

(defun set-time-out (delay fn)
  "setTimeout(fn, delay)

Parameters:
+ DELAY: delay timeout in milliseconds
+ FN: lisp callback function"
  (declare (function fn)
           (real delay))
  (js-set-timeout
   (lambda-js-callback :undefined ()
     (funcall fn))
   (round delay)))

(defmacro wait (delay &body body)
  "Wait `delay' milliseconds and execute `body'. "
  `(set-time-out ,delay (lambda () ,@body)))

(defun event-name (type)
  (etypecase type
    (keyword (js-like-case (symbol-name type)))
    (string type)))

(defun add-event-listener (elem type fn)
  "elem.addEventListener(type, fn)

Argument:
`type' could be
    {string | keyword}
if is `keyword', turn it into js-like string first.
`fn' should be a Lisp function receiving the JS event object."
  (declare (type (or string keyword) type))
  (declare (function fn))
  (wecl/dom:|addEventListener|
   elem
   (event-name type)
   (lambda-js-callback :undefined ((event :js-ref))
     (funcall fn event))))

(defvar *elem-cache* (make-hash-table :test #'equal)
  "Cache of static DOM elements by id.")

(defun get-elem-by-id (id)
  "Get element by `id'.
Return HTML element or signal an error if not found. "
  (or (gethash id *elem-cache*)
      (let ((elem (wecl/dom:|getElementById| [document] id)))
        (unless elem
          (error (format NIL "Cannot found elem with id `~A'. " id)))
        (setf (gethash id *elem-cache*) elem))))

(defvar *self* NIL
  "Used for self reference in `add-event'. ")

(defmacro add-event ((elem type &optional (event (gensym "EVENT")))
                     &body body)
  "Add event listener to `elem'.

Syntax:
`elem' is the HTML element
`*self*' could be used to refer `elem'
`event' is the callback `event' var
"
  (declare (symbol event))
  (let ((el (gensym "ELEM")))
    `(let* ((,el    ,elem)
            (*self* ,el))
       (add-event-listener
        ,el ,type
        (lambda (,event) (declare (ignorable ,event)) ,@body)))))

(defun create-elem (tag inner-html)
  "Create <tag>inner-html</tag> like HTML object. "
  (let ((elem (wecl/dom:|createElement| [document] tag)))
    (setf (inner-html elem) inner-html)
    elem))

(defun create-elem-text (tag text)
  "Create <tag>text</tag> like HTML object using textContent. "
  (let ((elem (wecl/dom:|createElement| [document] tag)))
    (setf (wecl/dom:|textContent| elem)
          (if (stringp text) text (format NIL "~A" text)))
    elem))

(defun append-children (parent children)
  (wecl/dom:|appendChild| parent children))

(defun add-css-class (elem class)
  (class-list-add (elem-class-list elem) class))

(defun remove-css-class (elem class)
  (class-list-remove (elem-class-list elem) class))

(defun has-css-class-p (elem class)
  (string= (class-list-contains-string (elem-class-list elem) class)
           "true"))

(defun attach-tooltip (elem tooltip)
  (let ((tooltip (create-elem "span" tooltip)))
    (add-css-class tooltip "tooltiptext")
    (add-css-class elem "tooltip")
    (append-children elem tooltip)))

(defun document-ready-p ()
  (member (document-ready-state [document])
          '("complete" "interactive")
          :test #'string=))

(defun wait-boot-then-call (fn)
  "Invoke `fn' only after WECL boot has completely finished."
  (js-on-boot-ready
   (lambda-js-callback :undefined ()
     (funcall fn))))

(defun on-dom-ready (fn)
  "Call `fn' when the DOM is ready and WECL boot is complete.

Waiting for boot completion avoids making the UI interactive while an
Asyncify operation is still in flight (which makes event callbacks fail)."
  (if (document-ready-p)
      (wait-boot-then-call fn)
      (add-event-listener [document] "DOMContentLoaded"
                          (lambda (event)
                            (declare (ignore event))
                            (wait-boot-then-call fn)))))

(defmacro do-children ((children parent) &body body)
  "Iterate over the child elements of `parent'.

Iterate by index instead of passing a Lisp callback to JS `forEach':
JavaScript collections (HTMLCollection) do not have `forEach' and a
synchronous JS->Lisp callback while Lisp is already calling JS would
re-enter WECL's async bridge."
  (let ((collection (gensym "CHILDREN"))
        (index      (gensym "INDEX"))
        (length     (gensym "LENGTH")))
    `(let* ((,collection (wecl/dom:|children| ,parent))
            (,length     (collection-length ,collection)))
       (dotimes (,index ,length)
         (let ((,children (collection-item ,collection ,index)))
           ,@body)))))

(defmacro do-charset ((char val char-set) &body body)
  "Iter over the `char-set' backward hash table. "
  `(maphash (lambda (,char ,val)
              (declare (ignorable ,char ,val))
              ,@body)
            ,char-set))

;; Widgets

(defun hide-elem (elem)
  (remove-css-class elem "fade-in")
  (add-css-class elem "fade-out"))

(defun show-elem (elem)
  (remove-css-class elem "fade-out")
  (add-css-class elem "fade-in"))

;;;; ui.lisp ends here
