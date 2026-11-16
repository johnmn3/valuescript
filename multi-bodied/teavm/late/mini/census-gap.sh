#!/usr/bin/env bash
# Census overload miniature (ember #14): run GenBridges on the miniature's fixture + clojure classes
# and list the inline-target primitive overloads the in-image Compiler can pick from literals,
# plus the Compiler-emitted clojure.lang calls (pin10: RT.seqOrElse in every deftype*/defrecord; constant-pool closure) and the clojure.lang helpers defrecord/defprotocol expand to (pin7 OPEN-PROOF 9).
# usage: census-gap.sh <mini-work-dir> [GenBridges.java]   (~3 s; needs a built miniature work dir)
set -euo pipefail
W=$1; HERE=$(cd "$(dirname "$0")" && pwd); SRC=${2:-$HERE/../gen/spike/late/GenBridges.java}
M2=${M2:-$HOME/.m2/repository}; CLJ=$M2/org/clojure/clojure/1.12.0/clojure-1.12.0.jar; ASM=$M2/org/ow2/asm/asm/9.8/asm-9.8.jar
T=$(mktemp -d); javac -nowarn -d "$T" -cp "$CLJ:$ASM" "$SRC"
java -cp "$T:$ASM:$W/c:$CLJ" spike.late.GenBridges "$T" - "$W/fx" "$CLJ" | grep GEN-BRIDGES
miss=0
for k in "S clojure/lang/Numbers divide (JJ)Ljava/lang/Number;" "S clojure/lang/Numbers divide (DD)D" "S clojure/lang/Numbers multiply (JJ)J" \
         "S clojure/lang/Numbers quotient (JJ)J" "S clojure/lang/Numbers remainder (JJ)J" "S clojure/lang/Numbers minus (JD)D" \
         "S clojure/lang/RT longCast (D)J" "S clojure/lang/Numbers unchecked_add (JJ)J" "S clojure/lang/Numbers and (JJ)J" "S clojure/lang/RT intCast (J)I" \
         "N clojure/lang/RecordIterator (Lclojure/lang/ILookup;Lclojure/lang/IPersistentVector;Ljava/util/Iterator;)V" \
         "S clojure/lang/MapEntry create (Ljava/lang/Object;Ljava/lang/Object;)Lclojure/lang/MapEntry;" \
         "S clojure/lang/APersistentMap mapHasheq (Lclojure/lang/IPersistentMap;)I" \
         "N clojure/lang/LazySeq (Lclojure/lang/IFn;)V" "N clojure/lang/Delay (Lclojure/lang/IFn;)V" "S clojure/lang/Delay force (Ljava/lang/Object;)Ljava/lang/Object;" \
         "N clojure/lang/MethodImplCache (Lclojure/lang/Symbol;Lclojure/lang/IPersistentMap;Lclojure/lang/Keyword;)V" \
         "V clojure/lang/IPersistentMap valAt (Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;" "V clojure/lang/IPersistentMap valAt (Ljava/lang/Object;)Ljava/lang/Object;" \
         "V clojure/lang/IPersistentMap count ()I" "V clojure/lang/IPersistentMap seq ()Lclojure/lang/ISeq;" "V clojure/lang/IPersistentMap containsKey (Ljava/lang/Object;)Z" \
         "V clojure/lang/IPersistentMap entryAt (Ljava/lang/Object;)Lclojure/lang/IMapEntry;" "V clojure/lang/IObj withMeta (Lclojure/lang/IPersistentMap;)Lclojure/lang/IObj;" "V clojure/lang/IHashEq hasheq ()I" \
         "S clojure/lang/RT seqOrElse (Ljava/lang/Object;)Ljava/lang/Object;"; do
  if grep -qxF "$k" "$T/bridges-kept.txt"; then echo "KEPT $k"; else echo "MISS $k"; miss=$((miss + 1)); fi
done
rm -rf "$T"; [ $miss -eq 0 ] && echo CENSUS-GAP-CLOSED || { echo "CENSUS-GAP misses=$miss"; exit 1; }
