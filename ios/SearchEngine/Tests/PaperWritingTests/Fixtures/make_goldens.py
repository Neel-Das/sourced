"""Records what the Python server answers, for the Swift tests to match.

    backend/.venv/bin/python make_goldens.py [folder] [made-up claims]

Everything is made up or from backend/fixtures; nothing is looked up online.
"""

import asyncio
import glob
import json
import os
import random
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
BACKEND = os.path.abspath(os.path.join(HERE, "../../../../../backend"))
OUT = sys.argv[1] if len(sys.argv) > 1 else HERE
MADE_UP = int(sys.argv[2]) if len(sys.argv) > 2 else 500

# The server's own settings have no place here.
for name in [n for n in os.environ if n.startswith("SOURCED_")]:
    del os.environ[name]
os.environ["SOURCED_MOCK"] = "1"
sys.path[:0] = [BACKEND, os.path.join(BACKEND, "tests")]
import test_significance  # noqa: E402
from app import llm  # noqa: E402
from app.schemas import Paper  # noqa: E402

llm.settings.max_abstract_chars, llm.settings.summary_max_papers = 2600, 8
rng = random.Random(11)
TAGS = test_significance.TAGS


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, (list, tuple)):
        for v in value:
            yield from strings(v)


tested = [t for name, test in vars(test_significance).items() if name.startswith("test_")
          for mark in getattr(test, "pytestmark", []) for t in strings(mark.args[1:]) if len(t) > 12]
P_VALUES = [t for t in tested if len(t) < 28]
CLAIMS = list(dict.fromkeys(t for t in tested if len(t) >= 28)) + [
    test_significance.SEEN, test_significance.ABSTRACT, "", "(", "n.s.", "Lean mass rose (p = 0.01",
    "Sj\u00f6gren\u2019s symptoms didn\u2019t significantly change (p\u202f=\u202f0.2).",
    "Weight fell \u2014 not significantly (p = 0,34) \u2014 but strength rose.",
    "Two of three trials found no significant effect; one showed a reduction (p&lt;0.01).", "x" * 3100]

papers = []
for path in sorted(glob.glob(os.path.join(BACKEND, "fixtures", "*.json"))):
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    papers += [Paper(**p) for p in (data["papers"] if isinstance(data, dict) else data)]
sentences = [s for p in papers for s in re.split(r"(?<=[.!?])\s+", p.abstract or "") if s]

SUBJECTS = ["Creatine", "Serum creatinine", "Lean mass", "Sleep quality", "GFR", "Whey", "The high-dose group"]
VERBS = ["rose", "did not change", "significantly improved", "did not significantly differ", "was not associated with risk",
         "may improve", "trended toward a significant fall", "was significantly lower than placebo", "had no effect on strength",
         "reached statistical significance", "fell", "was similar", "showed clinically significant gains"]
STATS = ["", " (p = 0.03)", " (p = 0.34)", " (P<.001)", " (p > 0.05)", " (SMD 0.4; 95% CI 0.1-0.7; p = .02)", " p=0.051",
         " (p for interaction = 0.01)", " (p = 0.01, 0.40)", " (I2 = 40%, p = 0.04)", " (p = 1.2 \u00d7 10\u207b\u2075)", " (p = 0.05)"] \
    + [f" ({p})" for p in P_VALUES]
JOINS = [", but ", " and ", "; ", ". ", " with no significant change in ", ", although ", " while ", ", and no ", " \u2014 ", ", "]


def made_up():
    text = ""
    for i in range(rng.randint(1, 3)):
        text += (rng.choice(JOINS) if i else "") + f"{rng.choice(SUBJECTS)} {rng.choice(VERBS)}{rng.choice(STATS)}"
    return text + rng.choice([".", "", " in women but not in men."])


claims = list(dict.fromkeys(CLAIMS + sentences + [made_up() for _ in range(MADE_UP)]))


def paper(i, abstract):
    return Paper(id=str(i), title="T", abstract=abstract)


def case(answer, given):
    enough, found, conflicts, caveats = llm.validate_summary(answer, len(given), given)
    return {"answer": answer, "abstracts": [p.abstract for p in given],
            "claims": [c.model_dump(mode="json") for c in found], "conflicts": conflicts, "caveats": caveats}


def one(text, tag="significant", abstract=""):
    return case({"claims": [{"text": text, "citation_indexes": [1], "significance": tag}], "caveats": []}, [paper(1, abstract)])


def without_p(text):
    return re.sub(r"\s*\([^()]*\)", "", text)


answers = [one(without_p(made), rng.choice(TAGS), " ".join([made, *rng.sample(claims[-MADE_UP:], 2)]))
           for made in claims[-MADE_UP:]]
answers += [one(without_p(s), "significant", " ".join(sentences[max(0, i - 2):i + 3])) for i, s in enumerate(sentences)]
two = [paper(1, test_significance.ABSTRACT), paper(2, None)]
good = {"text": "Lean mass rose (2) by 7% (95% CI 3-11) [1, 2] in (24) weeks (study 1).", "citation_indexes": [2, 1, 2, 9, 0],
        "significance": " Significant "}
answers += [case(a, two) for a in [
    {}, {"claims": "no"}, {"claims": [None, 3, "x", {}]}, {"claims": [good, good, {**good, "text": good["text"].upper()}]},
    {"claims": [{**good, "citation_indexes": c} for c in ([], [3], [1.0], [1.5], [True], ["1"], None, 1, [-1], [1e300])]},
    {"claims": [{**good, "text": t} for t in (None, 5, "", "  ", "(1)", " padded . ")]},
    {"claims": [{**good, "text": f"Claim {i}", "significance": s} for i, s in enumerate([None, 1, "MIXED", "odd", "not_reported"])]},
    {"claims": [{**good, "text": f"Claim {i}"} for i in range(20)], "caveats": [f"Limit {i}" for i in range(20)]},
    {"claims": [good], "caveats": ["", None, 4, " Pooled (2) trials. ", "In 2 (10) people."], "conflicts_noted": True},
    {"claims": [good], "conflicts_noted": "yes", "caveats": "none"}, {"claims": [good], "conflicts_noted": 1},
    {"claims": [{**good, "text": test_significance.SEEN}, {**good, "text": "Urea did not significantly rise, at all: (p = 0.004)."}]},
    {"claims": [{**good, "citation_indexes": [1], "text": "Creatine did not significantly alter creatinine."},
                {**good, "citation_indexes": [1], "text": "Creatine had no significant effect on creatinine levels."}]},
]]
answers += [case({"claims": [{**good, "citation_indexes": [8, 9]}]}, [paper(i, "A") for i in range(8)]),
            case({"claims": [good]}, [])]

odd = [Paper(id="a", title="No details"), Paper(id="b", title="Long", authors=["Ann One", "Bo Two"], journal="", year=0, is_preprint=True,
                                                abstract="Aim. " + "Background \u00e9. " * 200 + "P = 0.06. " + "Conclusion. " * 100, tldr="Short."),
       Paper(id="c", title="Blank", abstract="  ")]


async def breakdowns():
    out = []
    for p in papers + odd:
        for full in (None, "Results. It helped."):
            async def source(_paper, full=full):
                if full:
                    head = f"Abstract:\n{llm._trim_abstract(_paper.abstract)}\n\n" if _paper.abstract else ""
                    return f"{head}Full text (selected sections):\n{full}", True
                return f"Abstract:\n{llm._trim_abstract(_paper.abstract or '')}", False
            llm._source_text = source
            prompt, _ = await llm.explain_prompt(p)
            out.append({"paper": p.model_dump(mode="json"), "full_text": full, "prompt": prompt and prompt.user})
    return out


def synthesis(given):
    prompt, _ = llm.summary_prompt("does it help?", given)
    return {"papers": [p.model_dump(mode="json") for p in given], "prompt": prompt.user}


def rules(system, schema, limit):
    return {"system": system, "schema": json.dumps(schema, ensure_ascii=False, separators=(",", ":")), "max_tokens": limit}


def save(name, value):
    with open(os.path.join(OUT, name + ".json"), "w", encoding="utf-8") as f:
        json.dump(value, f, ensure_ascii=False, separators=(",", ":"))
        f.write("\n")


save("claims", [{"text": t, "reading": list(llm._read(t)), "tags": [llm._checked_significance(t, tag) for tag in TAGS]} for t in claims])
save("answers", answers)
save("prompts", {
    "synthesis": rules(llm._SUMMARY_SYSTEM, llm._SUMMARY_SCHEMA, llm.summary_prompt("q", [])[0].max_tokens),
    "breakdown": rules(llm._EXPLAIN_SYSTEM, llm._EXPLAIN_SCHEMA, asyncio.run(llm.explain_prompt(papers[0]))[0].max_tokens),
    "syntheses": [synthesis(papers[:3]), synthesis(papers + papers), synthesis(odd)],
    "breakdowns": asyncio.run(breakdowns()),
})
