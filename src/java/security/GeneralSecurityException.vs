(ns java.security.GeneralSecurityException
  "java.security.GeneralSecurityException — the JDK's security exceptions' base, and the three javax.crypto and
   java.security throw: NoSuchAlgorithmException, InvalidKeyException, InvalidAlgorithmParameterException. Throwable's
   constructors are vs.interop's generic ones." {:vs/lang true}
  (:require [vs.interop :as i]))

(i/register-class! "java.security.GeneralSecurityException" {:super "java.lang.Exception" :interfaces []})
(i/register-class! "java.security.NoSuchAlgorithmException" {:super "java.security.GeneralSecurityException" :interfaces []})
(i/register-class! "java.security.InvalidKeyException" {:super "java.security.GeneralSecurityException" :interfaces []})
(i/register-class! "java.security.InvalidAlgorithmParameterException"
  {:super "java.security.GeneralSecurityException" :interfaces []})
