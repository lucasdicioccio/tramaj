<p align="center">
  <img src="branding/assets/lockup-horizontal.png" alt="tramaj" width="420">
</p>

# tramaj

A small template language for turning a JSON value into a document tree.

Templates are meant to be comfortable to write by hand *and* easy for an LLM to
emit: a HAML-like block syntax for structure, a `jq`-flavoured expression
language for the data half, and a deliberately tiny builtin set. Rendering is
decoupled from the language — evaluation produces a generic `Node` AST, and it
is the host that decides whether that becomes Halogen HTML, JSON, or anything
else.

A template is an optional block of `@name=expr` bindings followed by a root
expression:

```
@items=$ctx.items
@n=cardinality($items)
.div(class: "items",
  .h1("Items"),
  .p("there are `$n` of them"),
  .ul(map($items, (i) => .li(action("on-click", "select", {"id": $i.id}), $i.name))))
```

Bindings are evaluated once, in order. `` `$n` `` interpolates into a string;
a bare `$path` can be used directly as a child. `action(...)` attaches an
opaque, structured action to an element — the language recognises the syntax
but assigns it no meaning, leaving the host to map the key onto a real event
handler.

## Language at a glance

Tramaj is expression-oriented: documents *are* values, so an element or
fragment can be bound, passed to a lambda, and returned from one — which is
what makes the JSX-children pattern work without a separate template-value
category.

```
@kids=.(.p("one"), .p("two"))            -- a fragment, as an ordinary value
@panel=(title, children) =>
  .section(.h2($title), $children)

.main($panel("Deployment", $kids))
```

The core features that shape everyday templates: a normative JSON interchange
format for the evaluated document ([`specs/node-json.md`](specs/node-json.md))
in which scalars stay scalars and an element may carry many actions;
`a <> b` concatenation over strings, arrays and objects; `--` comments to the
end of the line; imports whose parameters may arrive in three ways — an
expression, a `ctx(path)` hole marking a read of the importing program's own
context, or omission, saturated later by calling the import; action adaptation
restricted to a static prefix; and static analyses that answer what a program
imports, what actions it can emit, what context it reads and which import
parameters are still unsupplied — without evaluating it.

v3 adds symbolic values and constraints. `?(key)` allocates an opaque symbol,
`!constraint(name, ...)` emits a constraint, and evaluation can run in
`Symbolic` mode to produce an envelope of root value, symbols and constraints
for a host solver rather than a finished document
([`specs/v3-symbols.md`](specs/v3-symbols.md)).

v4 adds a nominal type algebra: type declarations, type parameters through
imports, typed annotations like `@x : T = e`, and `!type-constraint(...)` for
static type-level constraints. Types are resolved and erased before
evaluation; Tramaj fixes type identity, but a separate checker decides whether
the values satisfy it ([`specs/v4-types.md`](specs/v4-types.md)).

**[`specs/reference.md`](specs/reference.md) is the reference** — the baseline
language as implemented: core AST, values, evaluation rules, surface syntax and
its desugarings, imports, actions, builtins, and what is deliberately left
implementation-defined. Start there.

The shipped extensions live in their own normative documents:
[`specs/v3-symbols.md`](specs/v3-symbols.md) for symbolic values and
constraints, and [`specs/v4-types.md`](specs/v4-types.md) for the type
algebra and typed annotations.

Alongside those, three more current documents: [`specs/node-json.md`](specs/node-json.md)
is normative for the output wire format, [`specs/laws.md`](specs/laws.md) states
the properties the language is held to, and
[`specs/decisions.md`](specs/decisions.md) records which reading won wherever
the design drafts contradicted each other.

Everything else lives in [`specs/archive/`](specs/archive) — the v1, v2, v3
and v4 design drafts and earlier reference and design records. It is kept for
the reasoning in it, not because any of it is current; see
[that directory's README](specs/archive/README.md) for what each file was and
what replaced it.

## Packages

| Package | Language | What it is |
|---|---|---|
| [`tramaj/`](tramaj) | PureScript | The core (package name `tramaj-purs`): `Tramaj.Ast`, `Tramaj.Parser`, `Tramaj.Eval`, `Tramaj.Node`, `Tramaj.Analysis`. No DOM, no Halogen — usable from any host. |
| [`tramaj-halogen/`](tramaj-halogen) | PureScript | `Tramaj.Halogen.foldToHalogen` — folds an evaluated `Node` into `Halogen.HTML`, wiring each `action(...)` to the host's own `Action` type. Returns an *array*, since a fragment is several siblings with no wrapper. |
| [`tramaj-cli/`](tramaj-cli) | PureScript | Node CLI: template file + JSON context file → the evaluated AST as JSON on stdout. |
| [`playground/`](playground) | PureScript | Browser playground — edit a template and a JSON context, see the AST, the rendered HTML, and the actions it dispatches. |
| [`tramaj-hs/`](tramaj-hs) | Haskell | The same five modules on megaparsec + aeson, for evaluating server-side. No browser runtime. |
| [`tramaj-hpdf/`](tramaj-hpdf) | Haskell | Folds a `tramaj-hs` `Node` into a PDF with HPDF: headings, paragraphs, lists, `pre`, tables, images, line wrapping and pages, in bundled Noto Sans fonts (OFL) embedded as subsets, so any EU language, Greek and Cyrillic; missing glyphs are shown and reported. Needs the HPDF fork `cabal.project` pins. Factur-X invoices (PDF/A-3b with the CII XML attached). Plus a `tramaj-hpdf` CLI. Released as git tags (`tramaj-hpdf-v0.3.0.0`), not on Hackage. |
| [`tramaj-rs/`](tramaj-rs) | Rust | The same modules as a crate (`tramaj-rs`), a hand-written port kept in agreement through the corpus. |
| [`tramaj-cli-rs/`](tramaj-cli-rs) | Rust | A standalone CLI over `tramaj-rs`, the Rust counterpart of `tramaj-cli`. |
| [`tramaj-js/`](tramaj-js) | TypeScript | The same modules (`@lucasdicioccio/tramaj-js`): parser, evaluator, the Node JSON codec and the analyses. No React, no DOM. |
| [`tramaj-react/`](tramaj-react) | TypeScript | Folds a `tramaj-js` `Node` into React elements, the React counterpart of `tramaj-halogen`. |
| [`tramaj-py/`](tramaj-py) | Python | The same modules on the standard library alone, plus a `python -m tramaj` CLI. No dependencies. |
| [`tramaj-go/`](tramaj-go) | Go | The same modules as one Go package on the standard library alone, plus a `tramaj-go` CLI. No dependencies. |

`tramaj-halogen` is a separate package precisely so that `tramaj-purs` itself
never pulls in Halogen; that is what lets `tramaj-cli` (and any other
non-browser host) depend on the core alone.

## Six implementations, one grammar

`tramaj-hs`, `tramaj-rs`, `tramaj-js`, `tramaj-py` and `tramaj-go` are
hand-written ports of the PureScript core, not a shared core behind an FFI.
Agreement between them is enforced by a shared, language-neutral corpus at
[`corpus/`](corpus) — template / context / expected-JSON triples that all six
suites read directly (listed under *Running* in
[`corpus/README.md`](corpus/README.md)), rather than six hand-maintained
fixture tables that could drift silently. All of them check against the same
normative representation ([`specs/node-json.md`](specs/node-json.md)) too, so
a divergence shows up as a byte mismatch rather than a shrug.

Behavior that is legitimately implementation-specific (error message
wording, host-only checks) still lives in each suite's own tests.

The Haskell port already earned its keep: it caught a divergence that neither
side's own suite could have. PureScript's `Char` is a UTF-16 code unit, so
`\u{1F600}` and every other astral escape failed to parse there while parsing
fine in Haskell.

## Building

You need `purs` and `spago` on your `PATH` (e.g.
`npm install -g purescript spago`), plus GHC and `cabal` for the Haskell packages
(tested with GHC 9.10.3 and cabal 3.16, and with GHC 9.14.2 and cabal 3.18).

Anything that **bundles** — the playground and the CLI — also needs `esbuild`,
which `spago` shells out to and cannot supply itself. It is a devDependency here,
so `npm install` once in the repo root covers it:

```bash
npm install                        # esbuild, for `spago bundle`
export PATH="$PWD/node_modules/.bin:$PATH"
```

Without that (and without a global esbuild) `spago bundle` fails with
*"Failed to find esbuild. Have you installed it, and is it in your PATH?"*.
`playground/serve.sh` does both steps for you.

### PureScript

The four PureScript packages form a single [Spago](https://github.com/purescript/spago)
workspace rooted at this repository, so all commands run from the repo root:

```bash
spago build                 # all four packages
spago test -p tramaj-purs   # the fixture suite
spago run  -p tramaj-cli --args "template.txt context.json"
spago run  -p tramaj-cli --args "--lib greeter=greeter.txt template.txt context.json"
```

### Playground

The fastest way to get a feel for the language — a template box, a JSON context
box, and three live views of the result (the evaluated `Node` tree as JSON, that
tree folded to real HTML, and a log of the `action(...)` clicks it dispatches):

```bash
./playground/serve.sh            # bundle, then serve on http://localhost:8099
./playground/serve.sh --watch    # also rebuild on .purs changes (reload to see them)
PORT=9000 ./playground/serve.sh  # serve elsewhere
```

`--watch` also watches `tramaj/src` and `tramaj-halogen/src`, so it is a
usable loop for working on the language itself, not just on templates.

It is also the reference example of an *interactive* host: `Playground.Main`'s
`dispatchAction` turns every `action(...)` into a real Halogen action, where a
read-only host would pass `const Nothing` to `foldToHalogen`.

To produce a standalone CLI bundle:

```bash
# note: --outfile is resolved relative to the package directory
spago bundle -p tramaj-cli --platform node --outfile dist/tramaj-cli.js
node tramaj-cli/dist/tramaj-cli.js template.txt context.json
node tramaj-cli/dist/tramaj-cli.js --lib greeter=greeter.txt template.txt context.json
```

Repeat `--lib name=path` for as many libraries as a template's `import(...)`
calls need. There is no mode to detect: a library is just a program, and what
its root produces decides whether the CLI prints a document or a plain value.

Integers and floats are two number types, and the CLI keeps them apart in
the context it reads and in the JSON it prints: `3` stays `3` and `3.0` stays
`3.0`. The arithmetic builtins (`sum`, `product`, …) are an optional profile,
off unless `--arithmetic` is given:

```bash
node tramaj-cli/dist/tramaj-cli.js --arithmetic template.txt context.json
```

The CLI also has a static-analysis command that inspects a template without
evaluating it and without a context file:

```bash
node tramaj-cli/dist/tramaj-cli.js analyze imports template.txt
node tramaj-cli/dist/tramaj-cli.js analyze actions template.txt --lib greeter=greeter.txt
node tramaj-cli/dist/tramaj-cli.js analyze holes template.txt
node tramaj-cli/dist/tramaj-cli.js analyze unsupplied template.txt --lib greeter=greeter.txt
node tramaj-cli/dist/tramaj-cli.js analyze constraints template.txt --lib greeter=greeter.txt
node tramaj-cli/dist/tramaj-cli.js analyze symbols template.txt
node tramaj-cli/dist/tramaj-cli.js analyze arithmetic template.txt --lib greeter=greeter.txt
node tramaj-cli/dist/tramaj-cli.js analyze types template.txt --lib greeter=greeter.txt
node tramaj-cli/dist/tramaj-cli.js analyze all template.txt --lib greeter=greeter.txt
```

Each subcommand prints JSON to stdout. The `types`, `constraints`, and `all`
subcommands can fail with a type error (unresolved reference, partial type,
type-parameter collision) on stderr and a non-zero exit code, just like an
evaluate error.

CLI integration tests live in `tramaj-cli/test/run.sh`; run them with
`bash tramaj-cli/test/run.sh` (or `chmod +x tramaj-cli/test/run.sh && tramaj-cli/test/run.sh`).

### Haskell

```bash
cabal build all
cabal test unit
```

## Website

The site in [`website/`](website) is a [Kitchen-Sink](https://kitchensink-tech.github.io/)
project; `website/src/` is the source, `docs/` is what GitHub Pages serves.
To regenerate it:

```bash
./website/scripts/sync-playground.sh    # bundles playground/ into a static tramaj-playground.* page
kitchen-sink produce --srcDir website/src --outDir docs/
```

Run `sync-playground.sh` first whenever the playground or the core language
changes — it writes the mechanical, gitignored bundle that `kitchen-sink
produce` then reads from `website/src/`.

## Consuming from your own project

Both halves are on the PureScript registry (`tramaj-purs`, `tramaj-halogen`,
currently 0.5.0), so with a package set that does not yet list them, add them
as registry extra packages in your `spago.yaml`:

```yaml
workspace:
  extraPackages:
    tramaj-purs: 0.5.0
    tramaj-halogen: 0.5.0
```

`tramaj-hs` is on Hackage (0.5.0.0): add `tramaj-hs` to your `build-depends`.
To build from the repository instead, in your `cabal.project`:

```
source-repository-package
  type: git
  location: https://github.com/lucasdicioccio/tramaj.git
  tag: tramaj-hs-v0.5.0.0
  subdir: tramaj-hs
```

The other ports are on crates.io (`tramaj-rs`, `tramaj-cli-rs` 0.3.0), PyPI
(`tramaj` 0.3.0) and the Go module proxy
(`go get github.com/lucasdicioccio/tramaj/tramaj-go@v0.3.0`).
`@lucasdicioccio/tramaj-js` and `@lucasdicioccio/tramaj-react` are on npm at
0.2.0; their 0.3.0 is tagged and not yet published.

The version numbers are each package's own and do not name the language.
`tramaj-purs` 0.5.0, `tramaj-halogen` 0.5.0, `tramaj-hs` 0.5.0.0 and the
0.3.0 of `tramaj-rs`, `tramaj-cli-rs`, `tramaj` (PyPI), `tramaj-go`,
`tramaj-js` and `tramaj-react` implement the same language: v5, with the
`?shape` form and parse errors that point at an unclosed opener. Each passes
the whole shared corpus, skipping only the cases for the integer range it
does not have (`int53` or `int64`). The npm 0.2.0 releases are v5 without
`?shape`.

## Roadmap to a stable release

No package here has had a stable release yet. The language has gone through
five iterations: v1 (the original block/template split), v2 (expression-oriented
documents, static analyses and the normative Node JSON format), v3 (symbolic
values and constraints), v4 (types and type constraints), and v5 (integers and
floats as two types, arithmetic, sorting and number formatting, in all six
implementations). Assume anything can still change.

Done:

- expression-oriented documents: elements and fragments are ordinary values;
- syntax for combining and constructing records — `a <> b` over strings,
  arrays and objects, plus object shorthand and bare keys;
- `--` comments to the end of the line;
- the restrictions that make imports, action keys and adaptation statically
  analysable, and the analyses that read them;
- a normative output format both implementations must encode and decode;
- symbolic values (`?(key)`), constraints (`!constraint(...)`) and symbolic
  output mode ([`specs/v3-symbols.md`](specs/v3-symbols.md));
- nominal types, type parameters through imports, typed annotations and
  `!type-constraint(...)` ([`specs/v4-types.md`](specs/v4-types.md));
- integers and floats as two types, arithmetic builtins, `sort-by` and
  `format-number` (`specs/reference.md`, `specs/decisions.md` §18 and §20);
- a shared cross-implementation conformance corpus ([`corpus/`](corpus)),
  which all six implementations run in full.

Still open:

- revisit the naming and combinators of the primitives;
- array patterns, defaults and rest for the object binding patterns that
  `let` and lambda parameters now accept (`specs/reference.md` §8,
  `specs/decisions.md` §17);
- more regression and compatibility tests before anything is called stable.


## Publishing

Each package is released on its own: crates.io, npm, PyPI, Hackage, the
PureScript registry, or a git tag (`tramaj-go`, `tramaj-hpdf`).
[`RELEASING.md`](RELEASING.md) lists where each one is, at which version, and
the steps of a release.

## License

MIT — see [LICENSE](LICENSE).
