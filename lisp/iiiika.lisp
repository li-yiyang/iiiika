;;;; iiiika.lisp ---- IIIIka rules engine

;; File:        character-sets.lisp
;; Description: Character sets in Nintendo Switch input methods
;; Author:      凉凉
;; Maintainer:  凉凉
;; Copyright (c) 2026, 凉凉, all rights reserved
;; Created: 2026-11-27 15:42
;; Version: 0.0.1
;; Last-Updated: 2026-11-27 15:42
;;           By: 凉凉
;; URL:
;; Keywords:
;; Compatibility:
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

(defpackage :iiiika
  (:use :cl)
  (:export
   #:defcharacters
   #:defrule
   #:ikasu-char
   #:ikasu))

(in-package :iiiika)


;;;; Utils

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun make-keyword (elem)
    "Make keyword (copied from alexandria:make-keyword). "
    (the keyword (intern (string elem) :keyword)))

  (defun param-case (str)
    "Make string like `param-case'. (like `str:param-case'). "
    (declare (string str))
    (the string
         (map 'string
              (lambda (char)
                (if (char= char #\_) #\- char))
              (string-upcase str)))))


;;;; Characters

(declaim (type hash-table *character-sets*))
(eval-when (:compile-toplevel :load-toplevel :execute)
  (defparameter *character-sets*
    (make-hash-table)
    "An hashtable for all characters sets.

Key: name of character set
Val: a plist of (:fwd forward-hash-table :bwd backward-hash-table)
"))

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun make-character-set (character-alist &optional char-set)
  "Create a character set CHAR-SET.
Return a plist of (:fwd FWD-SET-HASH-TABLE :bwd BWD-SET-HASH-TABLE).

Parameters:
+ CHARACTER-ALIST: an assoc list with elements like

      (:name . char)

  for example:

      (:question-mark . #\?)

+ CHAR-SET:
  + nil
  + a plist of (:fwd forward-hash-table :bwd backward-hash-table)
"
  (declare (type list character-alist char-set))
  (loop :with fwd-set := (or (getf char-set :fwd) (make-hash-table))
        :with bwd-set := (or (getf char-set :bwd) (make-hash-table))
        :for (name . char) :in character-alist
        :do (setf (gethash name fwd-set) char
                  (gethash char bwd-set) name)
        :finally (return (list :fwd fwd-set :bwd bwd-set)))))

(defmacro defcharacters (name &body characters)
  "Defines a character set with `name' and `characters'.

Syntax:

    (defcharacters NAME
      [(NAME . SINGLE-CHAR)
      |A-STRING-OF-CHARACTER
      |(PREFIX START END)]*)

Parameters:
+ NAME: keyword of character set name
+ CHARACTERS: each element should be like
  + single-char

        (:name . single-char) ;; the single character

  + string

        (:name . string)  ;; each character (not string)
                          ;; will be converted into CHAR-NAME keyword
                          ;; as the character

  + range

        (:prefix start end) ;; each character (from start to end)
                            ;; will be converted into PREFIX-CHAR keyword

For example:

    \"?!@\"             ;; => #\? #\! #\@
    (:english :lower-x) ;; => #\x
    (:english :upper-y) ;; => #\Y
"
  (flet ((char->cons (char &optional prefix)
           (declare (character char))
           (cons (make-keyword
                  (string-upcase
                   (if prefix
                       ;; JSCL has limited `format' support
                       (format NIL "~A-~C" prefix char)
                       (param-case (char-name char)))))
                 char)))
    (let ((alist ()))
      ;; expand characters to character-alist
      (loop :for def :in characters
            :do (cond ((characterp def)        ;; single-char
                       (push (char->cons def) alist))
                      ((stringp def)
                       (map NIL (lambda (char)
                                  (unless (char= char #\Space)
                                    (push (char->cons char) alist)))
                            def))
                      ((consp (cdr def)) ;; list
                       (destructuring-bind (prefix start end) def
                         (loop for code from (char-code start) upto (char-code end)
                               do (push (char->cons (code-char code) prefix) alist))))
                      ((consp def)       ;; cons
                       (push def alist))
                      (T
                       (error (format NIL "Unsupported character definition of `~A'" def)))))
      `(progn
         (eval-when (:compile-toplevel :load-toplevel :execute)
           (setf (gethash ',name *character-sets*)
                 (make-character-set ',alist (gethash ',name *character-sets* NIL))))
         ',name))))

;; TODO: fuzzy search
(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun find-character (search)
  "Find characters in `*character-sets*'.
Return values are search-result, (character-setname character-name);
or `NIL' if could not found.

Parameter:
+ SEARCH:
  + explicitly: (:character-set-name :character-name)
  + explicitly but no character-name: (:character-set-name char)
  + ambigiously: char or character-name

Note this will only find the EXACTLY the character.
"
  (cond ((null search)
         NIL)
        ((listp search)
         (destructuring-bind (set-name char) search
           (let ((set (gethash set-name *character-sets*)))
             (when set
               (if (characterp char)
                   (let ((name (gethash char (getf set :bwd))))
                     (when name (values name (list set-name name))))
                   (let ((chr  (gethash char (getf set :fwd))))
                     (when chr  (values chr  (list set-name char)))))))))
        ((characterp search)
         (block search
           (maphash (lambda (name sets)
                      (let ((got (gethash search (getf sets :bwd))))
                        (when got (return-from search (values got (list name got))))))
                    *character-sets*)))
        (T
         (block search
           (maphash (lambda (name sets)
                      (let ((got (gethash search (getf sets :fwd))))
                        (when got (return-from search (values got (list name search))))))
                    *character-sets*))))))


;;;; Core

(define-condition iiiika-error (error)
  ((elem :initarg :elem)
   (msg  :initarg :msg)))

(define-condition unknown-rule (iiiika-error) ())

(define-condition invalid-rule (iiiika-error) ())

(declaim (type boolean *strictp*))
(defparameter *strictp* T)

(declaim (type (or character string) *default-fallback-character*))
(defparameter *default-fallback-character*
  "ロ"
  "Default fallback character when `ikasu-char' failed
to find rule for the input character. ")

(declaim (type hash-table *rule-table*))
(defparameter *rule-table*
  (make-hash-table)
  "A simplified mapping rule table.

The rule table should be like:

    {char | keyword} -> ({char | keyword | list})

FROM
+ `char' chinese word;
+ `keyword' nickname of the `char',
  also could be used as defining phrase and shortcuts;

TO
+ `char' and `keyword' should be another FROM element
  in `*rule-table*';
+ `list' should be the character (use `find-character'
  to index the character)

Use `defrule' and `defrule*' to define the mapping rule.
")

(defun ikasu-char (char &optional (fallback *default-fallback-character*))
  "Make char ikasu by `*rule-table*'.
Return an ikasu string. "
  (declare (type (or character keyword list) char))
  (handler-case
      (with-output-to-string (stream)
        (labels ((evaluate (char)
                   (etypecase char
                     ((or character keyword)
                      (or (mapcar #'evaluate (gethash char *rule-table*))
                          (when (and (characterp     char)
                                     (find-character char))
                            (write-char char stream))
                          (error 'unknown-rule :elem char :msg :unknown-rule)))
                     (list
                      (write-char (or (find-character char)
                                      (error 'unknown-rule :elem char
                                                           :msg :unknown-char))
                                  stream)))))
          (values (evaluate char) NIL)))
    (unknown-rule (err)
      (values fallback (list (slot-value err 'msg)
                             (slot-value err 'elem))))))

(defun ikasu (input)
  "Make `input' ikasu.
Return an ikasu output string.
The input white spaces will be ignored
and turned into single white space. "
  (let ((whitespace NIL))
    (with-output-to-string (output)
      (map NIL (lambda (char)
                 (cond ((or (char= char #\Newline)
                            (char= char #\Space))
                        (unless whitespace
                          (setf whitespace T)
                          (write-char #\Space output)))
                       (T
                        (setf whitespace NIL)
                        (write-string (ikasu-char char) output))))
           input))))

(defun define-rule (from to &optional (strict *strictp*))
  "Define rule for the `from' to `to'.
Return values are `from'.

Arguments:
+ `from'   should be {character | keyword}
  `from'   should not be character;
+ `to'     should be ({character | keyword | list})
+ `strict' raise error/warn when:
  + `from' is invalid ---> invalid-from-rule
  + `to'   is invalid ---> invalid-to-rule
"
  (declare (type (or character keyword) from))
  (declare (type list to))
  (loop for elem in to
        do (unless (or (characterp elem)
                       (keywordp   elem)
                       (and (listp elem)
                            (find-character elem)))
             (if strict
                 (error 'invalid-rule :elem elem :msg :invalid-to-elem)
                 (warn  'invalid-rule :elem elem :msg :invalid-to-elem))))
  (if (find-character from)
      (if strict
          (error 'invalid-rule :elem from :msg :locked-from)
          (warn  'invalid-rule :elem from :msg :locked-from))
      (setf (gethash from *rule-table*) to))
  from)

(defmacro defrule (from &rest to)
  "Wrap for `define-rule' for easy rule definition.

Syntax:
+ `from'

    {
      character ---> character
    | string    ---> only use first character
    | keyword   ---> keyword
    | symbol    ---> variable
    | list      ---> multiple from
    }
+ `to' elem:

   {
     character ---> character
   | string    ---> list of character
   | list      ---> list of `to' elem
   | keyword   ---> keyword
   | symbol    ---> variable
   }

Example:

    (defrule \"他\" :单人旁 #\也)
"
  (labels ((flatten (tree)
             (let (list)
               (labels ((iter (sub)
                          (when sub
                            (cond ((and (listp sub)
                                        (keywordp (first  sub))
                                        (keywordp (second sub))
                                        (not (third sub))
                                        (find-character sub))
                                   (push (list 'quote sub) list))
                                  ((consp sub)
                                   (iter (car sub))
                                   (iter (cdr sub)))
                                  (T (push sub list))))))
                 (iter tree))
               (nreverse list)))
           (to-elem (elem)
             (etypecase elem
               ((or character keyword) elem)
               (string (map 'list #'identity elem))
               (symbol elem)
               (list   (mapcar #'to-elem elem))))
           (single-rule (from to)
             (let ((from (etypecase from
                           ((or character keyword) from)
                           (string (aref from 0)))))
               `(define-rule ,from ,(cons 'list (flatten to))))))
    (let ((to (mapcar #'to-elem to)))
      (if (atom from)
          (single-rule from to)
          `(progn ,@(loop for fr in from collect (single-rule fr to)))))))

(defmacro defrule* (&body bindings)
  "Define multiple rules.

Syntax:
The `bindings' of each rule definition should
be like:

   (from . to)

Example:

    (defrule*
      (#\力 (:katakana :ka))
      (#\工 (:katakana :e)))

See `defrule' for each `from' and `to' syntax. "
  `(progn
     ,@(loop for (from . to) in bindings
             collect `(defrule ,from ,@to))))

;;;; iiiika.lisp ends here
