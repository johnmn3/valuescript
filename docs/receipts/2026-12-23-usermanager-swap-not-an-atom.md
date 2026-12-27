# usermanager stopped at `swap: not an atom` (K6, 2026-12-22 / 23 ET)

`vs run` of usermanager (143 libraries) stopped at start, at top-level form 9816, and after that fix at form 10294. Two
defects, one message: a library's definitions run in an order that extends a protocol before it exists. Pair
`f5e58ef8e00f64db` throughout.

## Form 9816: value definitions were installed ahead of the source

`vs run` installs a library's fresh records ahead of the program's source, in name order. A value definition runs when
installed, so clout's `(defrecord CompiledRoute … Route …)` ran before `(defprotocol Route …)`. Now only fn definitions
are installed ahead (`src/vs/toolchain/session.vs` `run-installs`, `afc367ed128`).

| reproduction                                                | before                                    | after         |
| ----------------------------------------------------------- | ----------------------------------------- | ------------- |
| a library with a protocol and a record that implements it   | `RUN-TRIP form 9393 … swap: not an atom`  | `area 12`     |
| a library with a multimethod and a def that calls it        | `RUN-TRIP form 9390 … unbound fn`         | `answer :got-a` |

## Form 10294: a method's body was filed under another file

A record carries its form's number in the file that defined it, and the records writer joined every record of a request
that had one number. A protocol method's body is written late, while another file compiles, so it joined that file's form
of the same number: `next.jdbc.protocols/unwrap` (form 8 of its file) carried `default_options.clj`'s form 8,
`(extend-protocol p/Preparable …)`. Installing `unwrap` ran it. Now the body goes to the file that defines its namespace
(`src/vs/toolchain/records.vs` `other-file-definer`, `c3c84c56a2d`).

Two files, `p.clj` with three protocols and `u.clj` with a record that extends them:

```
before   q.p/uw <- u.clj [fn meta meta.1]        and no q.d/__form3
after    q.p/uw <- p.clj [fn]
         q.d/__form3 <- u.clj [meta meta.1]
```

In usermanager's own tree 13 of 3,751 definitions were under the wrong file, 9 of them with another form's modules; after,
0 of 3,777. The shipped `records/` had none. The statements of its two `(ns ^:no-doc …)` files also shared one name,
`^:no-doc/__form<n>`: 12 before, 0 after (`4b5e30c39a8`).

## usermanager after both

At `4b5e30c39a8`, its records tree removed first:

```
first answer code=200 after 2002s
/ 200
/user/list 200
/user/form 200
/default 404          the program's own `(route/not-found "Not Found")`: it has no such route
second launch: first answer code=200 after 12765 ms
```

Its compile is far over the target for a first run (5 minutes), and its second launch over the target for that (1 second).
