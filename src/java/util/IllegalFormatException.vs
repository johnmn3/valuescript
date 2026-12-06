(ns java.util.IllegalFormatException
  "java.util.IllegalFormatException — the base of the format exceptions clojure.core/format throws (UP1 A6c;
   A6-CONTRACT.md §4): an IllegalArgumentException with no public constructor. This file requires every subclass,
   so a program that names IllegalFormatException (a catch of it) has each subclass's place in the hierarchy
   registered." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.IllegalFormatConversionException]
            [java.util.UnknownFormatConversionException]
            [java.util.MissingFormatArgumentException]
            [java.util.FormatFlagsConversionMismatchException]
            [java.util.IllegalFormatPrecisionException]
            [java.util.IllegalFormatWidthException]
            [java.util.IllegalFormatFlagsException]
            [java.util.MissingFormatWidthException]
            [java.util.DuplicateFormatFlagsException]
            [java.util.UnknownFormatFlagsException]
            [java.util.IllegalFormatCodePointException]
            [java.util.IllegalFormatArgumentIndexException]))

(i/register-class! "java.util.IllegalFormatException"
  {:super "java.lang.IllegalArgumentException"
   :interfaces []})
