# The design's §6; the coordinates live here rather than in a docstring, which must read complete at the REPL.
"""
    Rules.Latex

The LaTeX idiom: the spellings the house uses inside a formula, and the ones that render badly or not at
all. Each rule is a pattern over the prose, with code spans masked first so that a pattern about
mathematics never matches a code span that merely looks like one.

These are the third batch of the conversion. They are small, and they
are numerous for the same reason: each records one way a formula came out wrong on a page.
"""
module Latex

using ...Model
using ...Texts
using ...Texts

# The character of a line that opens or closes a fenced block — ``` or `~~~`, both CommonMark fences —
# or `nothing` for any other line.
function fence_char(line::AbstractString)
    Texts.fence_line(line) || return nothing
    return first(lstrip(line))
end

"""
    matching(pattern; mask = true) -> Function

A check that reports every line matching `pattern`.

# Arguments

- `pattern` — the pattern to look for.
- `mask` — whether single-backtick code spans are blanked first.

Returns the check function, which takes the text and the config and gives back one location per matching
line.
"""
function matching(pattern::Regex; mask::Bool = true)
    return function (text::AbstractString, cfg)
        out = Model.Location[]
        for (i, line) in pairs(split(text, '\n'))
            occursin(pattern, mask ? Texts.mask_code_spans(line) : String(line)) &&
                push!(out, Model.Location(; file = "", line = i, text = strip(String(line))))
        end
        return out
    end
end

"""
    pattern_rule(id, statement, why, pattern, breaking, complying, clause;
                 mask = true, filesets = …, more = …) -> Model.Rule

One rule of this family: a pattern, the two examples that show the check matches the statement, and the
prose that says why it exists.

# Arguments

- `id` — the rule's identifier.
- `statement` — the rule in plain English.
- `why` — what goes wrong without it.
- `pattern` — what the check looks for.
- `breaking` — a line the rule forbids.
- `complying` — the same line written correctly.
- `clause` — the clause of the statement these two are for.
- `mask` — whether code spans are blanked before matching.
- `filesets` — the file sets it runs over.
- `more` — further examples, as `(body, breaks, clause)` triples, for a statement with a second clause.

Returns the rule.
"""
function pattern_rule(id, statement, why, pattern, breaking, complying, clause;
                      mask::Bool = true,
                      filesets = [Model.FileSet.PAGES, Model.FileSet.RATIONALE, Model.FileSet.DOCSTRINGS],
                      more = Tuple{String,Bool,String}[])
    page(body) = "# A page\n\n" * body * "\n"
    hit = [Model.Location(; file = "docs/src/page.md", line = 3)]
    return Model.Rule(
        id = Symbol(id), statement = statement, why = why,
        intention = Model.Intention.DOCUMENTATION,
        filesets = filesets,
        check = Model.ProgramCheck(Model.Input.SOURCE_TEXT, matching(pattern; mask), false),
        examples = vcat([
            Model.TextExample(Model.FileSet.PAGES, page(breaking), hit, clause),
            Model.TextExample(Model.FileSet.PAGES, page(complying), Model.Location[], clause),
        ], [Model.TextExample(Model.FileSet.PAGES, page(b), breaks ? hit : Model.Location[], c)
            for (b, breaks, c) in more]))
end

const DOLLAR_MATH = r"\$[^$\n]*[\\_^{}][^$\n]*\$"
const FORMULA_GLYPHS = r"[≤≥≠∈∉∇Δ⟨⟩‖√×⋅]"
# Every glyph above is also legal Julia — `≤`, `×`, `⋅`, `√` and `∈` are operators, `Δ` is an ordinary
# letter in a name — so the glyph alone cannot tell a formula from code. What tells them apart is
# syntax: a call, an index, a keyword argument, an assignment, a field access or a lambda arrow is code
# and nothing else. A code span holding one of those is naming code, however mathematical it looks.
const CODE_SYNTAX = r"[(\[{=;\"]|->|\w\.\w"
# Julia prints an array's dimensions this way, and a docstring quoting that print is quoting code.
const DIMENSIONS = r"^\d+(?:×\d+)+$"

# The lines on which a formula between dollar signs starts. A paragraph is read whole, as Markdown reads
# it: a code span may open on one line and close on the next, and a formula may be wrapped across a line
# break. Read line by line, a span begun on the line before made the line's own backticks pair wrongly and
# hid the formula after them, and a wrapped formula was never seen (GBGCloudPhysics' wiring rehearsal,
# 2026-12-19: three formulas, none reported).
# A dollar opens only before a non-space and closes only after one, as Julia's Markdown reads them; a price
# and the next price a line later are not a formula.
const DOLLAR_ACROSS = r"\$(?!\s)(?:[^$\n]*[\\_^{}][^$\n]*|[^$\n]*\n[^$\n]*[\\_^{}][^$\n]*|[^$\n]*[\\_^{}][^$\n]*\n[^$\n]*)(?<!\s)\$"
function dollar_lines(lines)
    hits = Set{Int}()
    fenced = nothing; start = 0; par = String[]
    function read_paragraph()
        isempty(par) && return
        joined = join(par, '\n')
        masked = replace(joined, r"(?<!`)`(?!`)[^`]+(?<!`)`(?!`)" => m -> replace(m, r"[^\n]" => " "))
        # A docstring's escaped dollar is a dollar on the page; its backslash is not mathematics.
        masked = replace(masked, "\\\$" => "\$")
        for m in eachmatch(DOLLAR_ACROSS, masked)
            push!(hits, start + count(==('\n'), SubString(masked, 1, prevind(masked, m.offset))))
        end
        empty!(par)
    end
    for (i, line) in pairs(lines)
        c = fence_char(line)
        if c !== nothing
            read_paragraph(); fenced = fenced === nothing ? c : c == fenced ? nothing : fenced; continue
        end
        fenced === nothing || continue
        isempty(strip(line)) && (read_paragraph(); continue)
        # A list item is a paragraph of its own.
        occursin(r"^\s*(?:[-*+]|\d+[.)])\s", line) && read_paragraph()
        isempty(par) && (start = i)
        push!(par, String(line))
    end
    read_paragraph()
    return hits
end

"""
    rendered_math(text, cfg) -> Vector{Model.Location}

Every formula not written in a double-backtick span: one delimited by dollar signs, and one put inside a
code span. The arguments are `text`, the file's prose, and `cfg`, which this rule does not read. Returns
one location per line.

A code span comes out as monospace, not as mathematics. Dollar signs render on a Documenter page, but
interpolate in a docstring; mathematics takes the one spelling that works in both, in every file.
"""
function rendered_math(text::AbstractString, cfg)
    out = Model.Location[]
    lines = split(text, '\n')
    dollars = dollar_lines(lines)
    fenced = nothing                   # the open fence's character
    for (i, line) in pairs(lines)
        raw = String(line)
        # A fenced block is code, and a code span is code: an interpolation such as `"\$(a)_\$(b)"` has
        # two dollars with an underscore between them and is not a formula. Both were read as one.
        # `~~~` fences as ``` does, and a fence closes only on its own character.
        c = fence_char(raw)
        c === nothing || ((fenced = fenced === nothing ? c : c == fenced ? nothing : fenced); continue)
        fenced === nothing || continue
        if i in dollars
            push!(out, Model.Location(; file = "", line = i, text = strip(raw)))
            continue
        end
        for m in eachmatch(r"(?<!`)`([^`\n]+)`(?!`)", raw)
            span = m.captures[1]
            occursin(FORMULA_GLYPHS, span) || continue
            occursin(CODE_SYNTAX, span) && continue                 # a call, an index, an assignment: code
            occursin(DIMENSIONS, strip(span)) && continue           # `64×64×64`, as Julia prints it
            # Every name a plain word, as the code's own are — `degree ≥ 2` compares a keyword — and no single
            # letter or Greek name, as a formula's are: `x ≤ y`, `Reλ ≥ 100` (GBGStreamingStatistics, 2026-10-03).
            names = [m.match for m in eachmatch(r"[\p{L}_][\p{L}\p{N}_!]*", span)]
            !isempty(names) && all(n -> isascii(n) && length(n) >= 3, names) && continue
            occursin(Regex("^\\s*" * Texts.NAME * "?\\s*\$"), strip(span)) && continue   # one token: an operator named
            # A lone glyph names an operator. A formula written tight — `u×v`, `∇⋅u` — is still a
            # formula, and skipping every span without whitespace let those through.
            length(strip(span)) == 1 && continue                    # `⋅` and its like
            push!(out, Model.Location(; file = "", line = i, text = "`" * span * "`"))
            break
        end
    end
    return out
end

const RENDERED_MATH = Model.Rule(
    id = Symbol("RULE.TEX.RENDERED_MATH"),
    statement = "Mathematics is written in a double-backtick span: never between dollar signs, and never inside a code span.",
    why = "One spelling of mathematics in every file, the owner's ruling of 2026-10-28: in a docstring a dollar sign interpolates, so mathematics there is written in double backticks, and a page writes it the same way although its dollars would render, so a formula reads, searches and moves between files unchanged. A code span renders as monospace, not as mathematics.",
    intention = Model.Intention.DOCUMENTATION,
    filesets = [Model.FileSet.PAGES, Model.FileSet.RATIONALE, Model.FileSet.DOCSTRINGS],
    check = Model.ProgramCheck(Model.Input.SOURCE_TEXT, rendered_math, false),
    examples = [
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe bound \$\\varepsilon_0\$ here.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "never between dollar signs"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe call `f(a,\nb)` with \$x_0\$ and `g(c)` here.\n",
            [Model.Location(; file = "docs/src/page.md", line = 4)], "never between dollar signs"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe bound \$|x| \\le 2 \\times\n10^{-18}\$ holds.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "never between dollar signs"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\n- the cost \$5 per run_time\n- and \$3 more\n\nThe fee is \$5 (see [^1])\nand \$10 after.\n",
            Model.Location[], "never between dollar signs"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe bound ``\\varepsilon_0`` here.\n",
            Model.Location[], "never between dollar signs"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe bound `x ≤ y` holds.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "never inside a code span"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe bound ``x \\le y`` holds.\n",
            Model.Location[], "never inside a code span"),
        # A code span holding code is not mathematics, however mathematical its glyphs look: `⋅` and `×`
        # are Julia operators, and `64×64×64` is how Julia prints an array's dimensions.
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe bound `x ≤ y` in `clamp(x ≤ y, lo, hi)`.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "never inside a code span"),
        Model.TextExample(Model.FileSet.PAGES,
            "# A page\n\nThe operator `⋅` contracts a `64×64×64` grid through `dot(u ⋅ v, w)`.\n",
            Model.Location[], "never inside a code span"),
        # a comparison of the code's own names is code (GBGStreamingStatistics, 2026-10-03); a Greek name is not
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nIt needs `degree ≥ 2` to be set.\n",
            Model.Location[], "never inside a code span"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nIt holds for `Reλ ≥ 100` only.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "never inside a code span"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe cross `u×v` and `∇⋅u` here.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "never inside a code span"),
        # Dollars in code are not mathematics: a docstring's fenced example and a code span hold
        # interpolations, and the same text in prose is reported.
        Model.TextExample(Model.FileSet.DOCSTRINGS,
            "\"\"\"\n    f(x)\n\nWrites `\"\\\$(a)_\\\$(b)\"`:\n\n```julia\nname = \"\\\$(a)_\\\$(b).h5\"\n```\n\"\"\"\nf(x) = x\n",
            Model.Location[], "never between dollar signs"),
        Model.TextExample(Model.FileSet.DOCSTRINGS,
            "\"\"\"\n    f(x)\n\nWrites `\"\\\$(a)_\\\$(b)\"`:\n\n~~~julia\nname = \"\\\$(a)_\\\$(b).h5\"\n~~~\n\"\"\"\nf(x) = x\n",
            Model.Location[], "never between dollar signs"),
        Model.TextExample(Model.FileSet.DOCSTRINGS,
            "\"\"\"\n    f(x)\n\nThe bound \\\$\\\\varepsilon_0\\\$ here.\n\"\"\"\nf(x) = x\n",
            [Model.Location(; file = "src/Example.jl", line = 4)], "never between dollar signs"),
    ])

# The thin spaces the statement excepts are those established typesetting sets, not tuning:
#   - before a differential, in every spelling of it: `\\,\\mathrm{d}x`, `\\, \\mathrm{d}x`, `\\,dx`,
#     `\\,d^3x`. A differential is `d` and one variable, a letter or a control word such as `\\theta`,
#     and then no letter: `a\\,d_k` is a product with an index, and reading any `d` as one let it through;
#   - before a unit and between units: `287.05\\,\\mathrm{J}`, `\\frac{\\text{J}}{\\text{kg}\\,\\text{K}}`,
#     `0\\,^\\circ\\mathrm{C}`, `5\\,\\%`. A unit is an SI symbol, with a prefix, set upright: a thin space
#     before an upright group that opens with one, before `^\\circ` or `\\%`, or anywhere inside an upright
#     group (`\\mathrm{J\\,kg^{-1}}`). Spaced from a variable, `a\\,m` is still a hit: `m` is not upright;
#   - between the digit groups of a number: `101\\,325`, three digits after the space.
# The rule once excepted the differential alone, and so told a package to print "287.05J/kgK" and
# "101325" (GBGCloudPhysics, the owner's ruling of 2026-12-20).
const UNIT_SYMBOL = r"(?:Y|Z|E|P|T|G|M|k|h|da|d|c|m|\\mu\s*|µ|μ|n|p|f|a|z|y)?(?:mol|cd|Hz|Pa|Wb|lm|lx|Bq|Gy|Sv|kat|min|bar|eV|rad|sr|\\Omega|Ω|°C|m|g|s|A|K|N|J|W|C|V|F|S|T|H|L|l|h)(?=[}^_\s\\]|$)"
# A thin space that is none of the three: not before a differential; not before a unit (after an
# optional `\frac{`, a `\mu` or `\mathrm{\mu}` prefix, or the empty group `{}` that keeps `^\circ` off the
# number); not before the next three digits of a number, the line break of a wrapped number allowed.
const THIN_SPACE = Regex(replace(raw"\\,(?!\s*(?:\\mathrm\s*\{\s*d\s*\}|\\mathrm\s+d|d)\s*(?:\^\{?\d+\}?)?\s*(?:\\[A-Za-z]+|[A-Za-z])(?![A-Za-z]))(?!\s*(?:\\frac\s*\{\s*)?(?:\\mu\s*|\\(?:mathrm|text|textrm)\s*\{\s*\\mu\s*\}\s*|\{\}\s*)?(?:\\(?:mathrm|text|textrm)\s*\{\s*UNIT|\^\s*\{?\s*\\circ|\\%|°))(?!(?<=\d\\,)\s*\d{3}(?!\d))",
                                 "UNIT" => UNIT_SYMBOL.pattern))
# The last group of a number's decimals may be shorter than three, as in the SI Brochure's `43\,279.168\,29`.
function decimal_tail(text::AbstractString, offset::Integer)
    before = SubString(text, 1, prevind(text, offset))
    after = SubString(text, nextind(text, nextind(text, offset)))
    return occursin(r"\d\.\d{3}(?:\\,\d{3})*$", before) && occursin(r"^\s*\d{1,2}(?!\d)", after)
end
const SPACING_PATTERNS = [
    (THIN_SPACE, "a thin space by hand", "The integral ``\\int f \\, g`` converges.", "The integral ``\\int f g`` converges."),
    (r"\\[;:](?![a-zA-Z])", "a medium or thick space by hand", "The product ``a \\; b`` is associative.", "The product ``a b`` is associative."),
    (r"\\!\\[bB]ig[lr]", "a negative thin space before a sized delimiter", "The sum ``\\!\\bigl( a \\bigr)`` is finite.", "The sum ``\\bigl( a \\bigr)`` is finite."),
    (r"\\!\\!", "doubled negative thin spaces", "The integral ``\\int\\!\\! f`` over the domain.", "The integral ``\\int f`` over the domain."),
]

# Whether the offset falls inside an upright group, `\mathrm{…}`, `\text{…}` or `\textrm{…}`, still open there.
function inside_upright(text::AbstractString, offset::Integer)
    for m in eachmatch(r"\\(?:mathrm|text|textrm)\s*\{", text)
        m.offset < offset || break
        depth, i = 1, m.offset + ncodeunits(m.match)
        while i < offset && depth > 0
            c = codeunit(text, i)
            depth += c == UInt8('{') ? 1 : c == UInt8('}') ? -1 : 0
            i += 1
        end
        depth > 0 && return true
    end
    return false
end

"""
    spacing(text, cfg) -> Vector{Model.Location}

Every place spacing inside a formula is set by hand rather than left to the renderer: a thin space, a
medium or thick space, a negative thin space pulling a sized delimiter closer, and two of those doubled.
The arguments are `text`, the file's prose, and `cfg`, which this rule does not read. Returns one
location per line.

Excepted, as the rule states: a thin space before a differential, a unit, or a number's digit group.
"""
function spacing(text::AbstractString, cfg)
    out = Model.Location[]
    lines = split(text, '\n')
    for (i, line) in pairs(lines)
        # Read in the page's spelling whichever surface this is: a docstring doubles every LaTeX
        # backslash, and each pattern below was written against a single one.
        masked = Texts.single_escapes(Texts.mask_code_spans(line))
        # A formula wrapped right after its thin space, or after `\,\mathrm`, finds its differential on the
        # next line, which is read with this one. GBGStreamingStatistics wrapped `\,\mathrm` /
        # `du` so, and was told it spaced by hand (2026-10-03).
        if i < length(lines) && occursin(r"\\,\s*(?:\\mathrm\s*)?$", masked)
            masked = masked * " " * strip(Texts.single_escapes(Texts.mask_code_spans(lines[i + 1])))
        end
        (any(p -> occursin(p[1], masked), SPACING_PATTERNS[2:end]) ||
         any(m -> !inside_upright(masked, m.offset) && !decimal_tail(masked, m.offset), eachmatch(THIN_SPACE, masked))) &&
            push!(out, Model.Location(; file = "", line = i, text = strip(String(line))))
    end
    return out
end

const SPACING = Model.Rule(
    id = Symbol("RULE.TEX.SPACING"),
    statement = "Spacing inside a formula is the renderer's, but for the thin spaces typesetting sets: no thin space except before a differential, before a unit or between units, and between the digit groups of a number; no medium or thick space, no negative thin space before a sized delimiter, and none of them doubled.",
    why = "Hand spacing is tuned to one renderer at one font size and is wrong in every other setting. The thin spaces excepted are typesetting's own, not tuning: a differential is set off from its integrand, and the SI Brochure (BIPM, 9th edition, 2019) separates a number from its unit by a space, the unit symbols of a product by a space or a half-high dot, and the digits of a long number into groups of three by a thin space. The rule excepted the differential alone until the owner's ruling of 2026-12-20, and so asked a package to print 287.05J/kgK.",
    intention = Model.Intention.DOCUMENTATION,
    filesets = [Model.FileSet.PAGES, Model.FileSet.RATIONALE, Model.FileSet.DOCSTRINGS],
    check = Model.ProgramCheck(Model.Input.SOURCE_TEXT, spacing, false),
    examples = vcat([[Model.TextExample(Model.FileSet.PAGES, "# A page\n\n" * breaking * "\n",
                                        [Model.Location(; file = "docs/src/page.md", line = 3)], clause),
                      Model.TextExample(Model.FileSet.PAGES, "# A page\n\n" * complying * "\n",
                                        Model.Location[], clause)]
                     for (_, clause, breaking, complying) in SPACING_PATTERNS]...,
                    # The exception, in each spelling of the differential; the same thin space before
                    # anything else is the first clause's hit.
                    [Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe integral ``\\int f \\, \\mathrm{d}x + \\int g\\,dx + \\int h\\,\\mathrm{d}x`` converges.\n",
                        Model.Location[], "except before a differential"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe integral ``\\int f \\, g \\, \\mathrm{d}x`` converges.\n",
                        [Model.Location(; file = "docs/src/page.md", line = 3)], "except before a differential"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe integrals ``\\int f\\,dx^2``, ``\\int g\\,d\\theta`` and ``\\int h\\,\\mathrm{d}^3x`` converge.\n",
                        Model.Location[], "except before a differential"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe product ``a\\,d_k`` here.\n",
                        [Model.Location(; file = "docs/src/page.md", line = 3)], "except before a differential"),
                     # a formula wrapped after `\,\mathrm`, its differential on the next line
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe moment ``\\int u^2 K(u)\\,\\mathrm\ndu`` is finite.\n",
                        Model.Location[], "except before a differential"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe moment ``\\int K(u)\\,\n\\mathrm{d} u`` is finite.\n",
                        Model.Location[], "except before a differential"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe product ``a\\,\nb_k`` is finite.\n",
                        [Model.Location(; file = "docs/src/page.md", line = 3)], "except before a differential"),
                     # before a unit and between units, set upright; spaced from a variable it is a hit
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe constant ``R_\\mathrm{a} = 287.05\\,\\frac{\\text{J}}{\\text{kg}\\,\\text{K}}``, at ``0\\,^\\circ\\mathrm{C}``, ``g = 9.81\\,\\mathrm{m\\,s^{-2}}``, ``5\\,\\%``.\n",
                        Model.Location[], "before a unit or between units"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe product ``a\\,m`` of the two.\n",
                        [Model.Location(; file = "docs/src/page.md", line = 3)], "before a unit or between units"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe ratio ``q\\,\\mathrm{LWC}`` here.\n",
                        [Model.Location(; file = "docs/src/page.md", line = 3)], "before a unit or between units"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe radius ``5\\,\\mu\\mathrm{m}``, ``20\\,°\\mathrm{C}``, ``5\\,{}^\\circ\\mathrm{C}``, ``20\\,\\mathrm{°C}``.\n",
                        Model.Location[], "before a unit or between units"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe state ``\\psi + \\,\\text{h.c.}`` here.\n",
                        [Model.Location(; file = "docs/src/page.md", line = 3)], "before a unit or between units"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe numbers ``\\pi = 3.141\\,592\\,65`` and ``43\\,279.168\\,29``, and ``p_0 = 101\\,\n325`` wrapped.\n",
                        Model.Location[], "between the digit groups of a number"),
                     # the digit groups of a number, three digits after each space
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe pressure ``p_0 = 101\\,325\\,\\mathrm{Pa}`` at sea level.\n",
                        Model.Location[], "between the digit groups of a number"),
                     Model.TextExample(Model.FileSet.PAGES,
                        "# A page\n\nThe count ``12\\,5`` here.\n",
                        [Model.Location(; file = "docs/src/page.md", line = 3)], "between the digit groups of a number")],
                    # The same rule on the other surface, where every LaTeX backslash is doubled. Both
                    # directions: a hand-spaced formula in a docstring is still reported, and the
                    # differential — which a docstring must write `\\\\,\\\\mathrm{d}x` — is not.
                    [Model.TextExample(Model.FileSet.DOCSTRINGS,
                        "module M\n\"\"\"\n    f(x)\n\nThe product ``a \\\\; b`` is associative.\n\"\"\"\nf(x) = x\nend\n",
                        [Model.Location(; file = "src/Example.jl", line = 5)], "a medium or thick space by hand"),
                     Model.TextExample(Model.FileSet.DOCSTRINGS,
                        "module M\n\"\"\"\n    f(x)\n\nThe integral ``\\\\int_\\\\Omega f\\\\,\\\\mathrm{d}x`` vanishes.\n\"\"\"\nf(x) = x\nend\n",
                        Model.Location[], "a medium or thick space by hand"),
                     Model.TextExample(Model.FileSet.DOCSTRINGS,
                        "module M\n\"\"\"\n    f(x)\n\nThe constant ``287.05 \\\\, \\\\frac{\\\\text{J}}{\\\\text{kg} \\\\, \\\\text{K}}`` here.\n\"\"\"\nf(x) = x\nend\n",
                        Model.Location[], "before a unit or between units")]))

const MATHBB_DIGIT = pattern_rule("RULE.TEX.MATHBB",
    "Blackboard bold is written only on a capital letter or k, the glyphs the renderer has; the identity is written \\mathbf{1}.",
    "KaTeX's blackboard font covers A–Z and k alone, so anything else — a digit, the identity \\mathbb{1} — silently renders as a plain glyph (GBGPeriodicFields' finding of 2026-07-17, checked against KaTeX's support table 2026-09-28).",
    # possessive, or a backtrack leaves the brace unconsumed and reads it as the argument
    r"\\mathbb\s*+(?:\{\s*+)?+(?![A-Zk](?![A-Za-z]))",
    "The identity ``\\mathbb{1}`` acts trivially.",
    "The identity ``\\mathbf{1}`` acts trivially.",
    "the identity is written \\mathbf{1}";
    more = [("The field ``\\mathbb 2`` of two elements.", true, "only on a capital letter or k"),
            ("The field ``\\mathbb{F}_2`` of two elements.", false, "only on a capital letter or k"),
            ("The ring ``\\mathbb{Z}[x]`` and the field ``\\mathbb k``.", false, "only on a capital letter or k"),
            ("The set ``\\mathbb{x}`` of points.", true, "only on a capital letter or k")])

const FRAC_UNBRACED = pattern_rule("RULE.TEX.FRAC_BRACED",
    "Both arguments of a fraction are braced.",
    "An unbraced fraction takes one character as its numerator and silently drops the rest.",
    r"\\[dt]?frac\s*[^{\s]",
    "The ratio ``\\frac12`` is a half.",
    "The ratio ``\\frac{1}{2}`` is a half.",
    "both arguments are braced")

"""
    LEFTRIGHT_ALLOWED

The formulas a package may write with `\\left` and `\\right`, each exactly as it stands in the text.
The list is empty unless a package names one, and a package names one only on the owner's answer: the
config is code, and no session changes it on its own.
"""
const LEFTRIGHT_ALLOWED = Model.Parameter(:leftright_allowed, String[])

"""
    leftright(text, cfg) -> Vector{Model.Location}

Every formula that uses `\\left` or `\\right` and is not on the package's list. The arguments are
`text`, the file's prose, and `cfg`, the package's config, which supplies the list. Returns one
location per formula.

A formula is an inline span between double backticks, or a whole ```math block; it is compared whole,
stripped of surrounding space, so an allowance is per formula and never per command.
"""
function leftright(text::AbstractString, cfg)
    allowed = Set{String}()
    for s in cfg.settings
        s.rule === LEFTRIGHT.id && s.name === :leftright_allowed && s.value isa Vector{String} &&
            union!(allowed, strip.(s.value))
    end
    sized(f) = occursin(r"\\(left|right)(?![a-zA-Z])", f)
    out = Model.Location[]
    lines = split(text, '\n')
    block = nothing; start = 0
    for (i, line) in pairs(lines)
        t = strip(line)
        if block === nothing && startswith(t, "```math") && Texts.fence_line(t)
            block = String[]; start = i; continue
        elseif block !== nothing
            if Texts.fence_line(t)
                f = strip(join(block, "\n"))
                sized(f) && !(f in allowed) && push!(out, Model.Location(; file = "", line = start, text = first(f, 120)))
                block = nothing
            else
                push!(block, String(line))
            end
            continue
        end
        for m in eachmatch(r"``(.+?)``", line)
            f = strip(m.captures[1])
            sized(f) && !(f in allowed) && push!(out, Model.Location(; file = "", line = i, text = f))
        end
    end
    return out
end

# The one package setting the allowance examples run under.
const LEFTRIGHT_EXAMPLE = [Model.Setting(rule = Symbol("RULE.TEX.LEFTRIGHT"), name = :leftright_allowed,
                                         value = ["\\left( \\frac{a}{b} \\right)"])]

const LEFTRIGHT = Model.Rule(
    id = Symbol("RULE.TEX.LEFTRIGHT"),
    statement = "\\left and \\right are not used, except in a formula the package lists in `leftright_allowed`, each formula listed exactly and on the owner's answer.",
    why = "An auto-sized delimiter sizes to its content, so the same bracket renders at different sizes in neighbouring formulas; a size chosen with \\bigl…\\bigr is the same everywhere. Where a formula needs one, the owner says so for that formula.",
    intention = Model.Intention.DOCUMENTATION,
    filesets = [Model.FileSet.PAGES, Model.FileSet.RATIONALE, Model.FileSet.DOCSTRINGS],
    check = Model.ProgramCheck(Model.Input.SOURCE_TEXT, leftright, false),
    parameters = Model.Parameter[LEFTRIGHT_ALLOWED],
    examples = [
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe norm ``\\left( u \\right)`` is bounded.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "not used"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe norm ``\\bigl( u \\bigr)`` is bounded.\n",
            Model.Location[], "not used"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\n```math\n\\left| u \\right|\n```\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "not used"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe ratio ``\\left( \\frac{a}{b} \\right)`` here.\n",
            Model.Location[], "except in a formula the package lists", LEFTRIGHT_EXAMPLE),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe ratio ``\\left( \\frac{a}{c} \\right)`` here.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "except in a formula the package lists", LEFTRIGHT_EXAMPLE),
    ])

const PARTIAL_BARE = pattern_rule("RULE.TEX.PARTIAL",
    "A partial derivative names its index as a symbol, not as a bare letter subscript.",
    "A bare index reads as a variable named i rather than as the direction differentiated in.",
    r"\\partial_[ijk](?![A-Za-z])",
    "The divergence ``\\partial_i u_i`` vanishes.",
    "The divergence ``\\partial_{x_i} u_i`` vanishes.",
    "not as a bare letter subscript")

const BOLDSYMBOL_UNBRACED = pattern_rule("RULE.TEX.BOLDSYMBOL_BRACED",
    "A bold symbol braces its argument.",
    "Unbraced, it bolds the next character alone and leaves the rest of the name upright.",
    r"\\boldsymbol(?!\{)",
    "The velocity ``\\boldsymbol u`` is solenoidal.",
    "The velocity ``\\boldsymbol{u}`` is solenoidal.",
    "braces its argument")

const INLINE_LEADER = r"^\s{0,3}([-*+>]|\d+[.)])\s"
const TWO_BACKTICK = r"(?<!`)``(?!`)"

"""
    inline_math_split(text, cfg) -> Vector{Model.Location}

Every place an inline math span is broken across a line by a list or blockquote leader. The arguments are
`text`, the file's prose, and `cfg`, which this rule does not read. Returns one location per break.

A span that opens on one line and is continued after a bullet marker does not close where its author
thinks: the marker lands inside the formula, and everything to the next marker renders as mathematics.
"""
function inline_math_split(text::AbstractString, cfg)
    out = Model.Location[]
    opened = 0
    for (i, line) in pairs(split(text, '\n'))
        # A blank line ends a paragraph, and a span cannot cross one: carried past it, one stray marker
        # — a docstring quoting the marker, a generated empty span — turned every list in the rest of
        # the file into findings three hundred lines away from it.
        isempty(strip(line)) && (opened = 0; continue)
        opened > 0 && occursin(INLINE_LEADER, line) &&
            push!(out, Model.Location(; file = "", line = i, text = "the span opened at line $opened: " * strip(String(line))))
        isodd(count(TWO_BACKTICK, String(line))) && (opened = opened > 0 ? 0 : i)
    end
    return out
end

const INLINE_MATH_SPLIT = Model.Rule(
    id = Symbol("RULE.TEX.INLINE_ONE_LINE"),
    statement = "An inline math span opens and closes on one line, never across a list or blockquote marker.",
    why = "A marker inside an open span lands in the formula, and the prose after it renders as mathematics.",
    intention = Model.Intention.DOCUMENTATION,
    filesets = [Model.FileSet.PAGES, Model.FileSet.RATIONALE, Model.FileSet.DOCSTRINGS],
    check = Model.ProgramCheck(Model.Input.SOURCE_TEXT, inline_math_split, false),
    examples = [
        Model.TextExample(Model.FileSet.PAGES,
            "# A page\n\nThe bound ``x \\le\n- y`` holds.\n",
            [Model.Location(; file = "docs/src/page.md", line = 4)], "never across a marker"),
        Model.TextExample(Model.FileSet.PAGES,
            "# A page\n\nThe bound ``x \\le y`` holds.\n\n- And a bullet.\n",
            Model.Location[], "never across a marker"),
        # A stray marker in one paragraph says nothing about the list after the next blank line.
        Model.TextExample(Model.FileSet.PAGES,
            "# A page\n\nUnset, it is ``.\n\n- And a bullet.\n- And another.\n",
            Model.Location[], "never across a marker"),
    ])

# ────────────────────────────────────────────────────────────── the bold symbols a package admits

"""
    MATHBF_ALLOWED

The bold strings a package admits, as written: `\\mathbf{…}`, `\\boldsymbol{…}`, `\\bm{…}`. Every package
is granted `\\mathbf{1}`, the identity; a [`Model.Setting`](@ref) lists the rest.
"""
const MATHBF_ALLOWED = Model.Parameter(:mathbf_allowed, String[])

"""
    mathbf(text, cfg) -> Vector{Model.Location}

Every use of bold that the package has not admitted. The arguments are `text`, the file's prose, and
`cfg`, the package's config, which supplies the admitted strings. Returns one location per use.

Bold in mathematics means one thing in a package and another in the next; a package states which strings
it uses, and every other one is a reader's guess.
"""
function mathbf(text::AbstractString, cfg)
    allowed = Set{String}(["\\mathbf{1}"])
    for s in cfg.settings
        s.rule === MATHBF.id && s.name === :mathbf_allowed && s.value isa Vector{String} && union!(allowed, s.value)
    end
    out = Model.Location[]
    for (i, line) in pairs(split(text, '\n'))
        # In the page's spelling on either surface, as `spacing` reads it: a docstring doubles every LaTeX
        # backslash, and a package listed `\\boldsymbol{\\kappa}` once for its pages and once for its docstrings.
        masked = Texts.single_escapes(Texts.mask_code_spans(line))
        # Every command that sets a symbol bold: reading `\\mathbf` alone let `\\boldsymbol{x}` stand in for
        # `\\mathbf{x}` unreported (GBGCloudPhysics' wiring rehearsal, 2026-12-19).
        for m in eachmatch(r"\\(?:mathbf|boldsymbol|bm)(?![A-Za-z])", masked)
            use = m.match * braced_group(masked, m.offset + ncodeunits(m.match))
            use in allowed && continue
            push!(out, Model.Location(; file = "", line = i, text = use * " in: " * strip(String(line))))
        end
    end
    return out
end

# The brace group opening at `from`, matched by depth, or nothing where none opens there: a package
# admits `\\mathbf{\\hat{k}}`, and a match that stopped at the first `}` never equalled what it listed.
function braced_group(line::AbstractString, from::Int)
    (from <= lastindex(line) && line[from] == '{') || return ""
    depth = 0; i = from
    while i <= lastindex(line)
        line[i] == '{' && (depth += 1)
        line[i] == '}' && (depth -= 1; depth == 0 && return String(line[from:i]))
        i = nextind(line, i)
    end
    return String(line[from:end])
end

# The one package setting the nested-brace examples run under.
const MATHBF_EXAMPLE = [Model.Setting(rule = Symbol("RULE.TEX.MATHBF"), name = :mathbf_allowed,
                                      value = ["\\mathbf{\\hat{k}}"])]

const MATHBF = Model.Rule(
    id = Symbol("RULE.TEX.MATHBF"),
    statement = "Bold is admitted only for the strings a package lists, plus the identity, which every package is granted.",
    why = "Bold means one thing in one package and another in the next; unlisted, it is a reader's guess.",
    intention = Model.Intention.DOCUMENTATION,
    filesets = [Model.FileSet.PAGES, Model.FileSet.RATIONALE, Model.FileSet.DOCSTRINGS],
    check = Model.ProgramCheck(Model.Input.SOURCE_TEXT, mathbf, false),
    parameters = Model.Parameter[MATHBF_ALLOWED],
    examples = [
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe velocity ``\\mathbf{u}`` is solenoidal.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "only the strings a package lists"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe identity ``\\mathbf{1}`` acts trivially.\n",
            Model.Location[], "only the strings a package lists"),
        # A listed string with nested braces is admitted whole, and an unlisted one beside it is not.
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe unit vector ``\\mathbf{\\hat{k}}`` here.\n",
            Model.Location[], "only the strings a package lists", MATHBF_EXAMPLE),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe unit vector ``\\mathbf{\\hat{u}}`` here.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3)], "only the strings a package lists", MATHBF_EXAMPLE),
        # Bold by any command: each spelling is a string of its own, listed as written.
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe position ``\\boldsymbol{x}`` and ``\\bm{u}``.\n",
            [Model.Location(; file = "docs/src/page.md", line = 3), Model.Location(; file = "docs/src/page.md", line = 3)],
            "only the strings a package lists"),
        Model.TextExample(Model.FileSet.PAGES, "# A page\n\nThe unit vector ``\\boldsymbol{\\hat{k}}`` here.\n",
            Model.Location[], "only the strings a package lists",
            [Model.Setting(rule = Symbol("RULE.TEX.MATHBF"), name = :mathbf_allowed, value = ["\\boldsymbol{\\hat{k}}"])]),
    ])

"""
    RULES

The rules of this batch, in the order they were converted.
"""
const RULES = Model.Rule[RENDERED_MATH, SPACING, MATHBB_DIGIT, FRAC_UNBRACED, LEFTRIGHT,
                         PARTIAL_BARE, BOLDSYMBOL_UNBRACED, INLINE_MATH_SPLIT, MATHBF]

end # module Latex