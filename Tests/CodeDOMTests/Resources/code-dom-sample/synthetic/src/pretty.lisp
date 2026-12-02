;;; definer names that fall back to PRINC — SBCL's pretty printer lays them out
(defstruct (,name (:include ,base)) a)
(defstruct (,name (:include ,(or include 'record)) (:conc-name ,conc) (:constructor ,ctor) (:copier ,copier) (:predicate ,pred) ,@passthrough) a)
(defstruct (,name (:print-object ,(lambda (object stream) (format stream "a long format string that is wider than the margin by itself" object))) (:x 1) (:y 2)) a)
(defstruct (,a ,b ,c ,d ,e ,f ,g ,h ,i ,j ,k ,l ,m ,n ,o ,p ,q ,r ,s ,t ,u ,v ,w ,x ,y ,z ,aa ,bb ,cc ,dd ,ee ,ff ,gg) a)
(defstruct ((,name . dotted-tail) "x" 1.5 #\a) a)
(defstruct ((a-very-long-symbol-name-number-one a-very-long-symbol-name-number-two) (a-very-long-symbol-name-number-three (nested-deeper-level with-more-words to-push-past-the-margin)) z) a)
