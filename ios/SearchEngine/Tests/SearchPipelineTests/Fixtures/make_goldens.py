"""Records what the Python server answers, for the Swift tests to match.

    backend/.venv/bin/python make_goldens.py [folder] [random searches]

Everything is made up or from backend/fixtures; nothing is looked up online.
"""

import asyncio
import builtins
import datetime
import glob
import html
import json
import os
import random
import sys
import urllib.parse
from html.entities import html5

HERE = os.path.dirname(os.path.abspath(__file__))
BACKEND = os.path.abspath(os.path.join(HERE, "../../../../../backend"))
OUT = sys.argv[1] if len(sys.argv) > 1 else HERE
SEARCHES = int(sys.argv[2]) if len(sys.argv) > 2 else 60
YEAR = 2026

# The server's .env has secrets and local settings, neither wanted here.
for name in [n for n in os.environ if n.startswith("SOURCED_")]:
    del os.environ[name]
os.environ["SOURCED_MOCK"] = "1"
real_open = builtins.open


def open_without_env(path, *args, **kwargs):
    if str(path).endswith(".env"):
        raise FileNotFoundError(path)
    return real_open(path, *args, **kwargs)


builtins.open = open_without_env
sys.path.insert(0, BACKEND)
from app import cache, llm, pipeline, ranking, schemas, study_type  # noqa: E402
from app.providers import LLMUnavailable  # noqa: E402


class FixedDate(datetime.date):
    @classmethod
    def today(cls):
        return cls(YEAR, 6, 1)


ranking.date = FixedDate
pipeline.settings.mock_mode = False
rng = random.Random(7)


def save(name, value):
    with real_open(os.path.join(OUT, name + ".json"), "w", encoding="utf-8") as f:
        json.dump(value, f, ensure_ascii=False, separators=(",", ":"))
        f.write("\n")


# --- questions -------------------------------------------------------------

QUESTIONS = """how much protein is optimal muscle growth
will coffee wreck my sleep
Is it OK to lift weights every day?
does creatine affect kidney function
kidney function and kidney damage
does ashwagandha help sleep
what is it
minoxydyl for hair loss
minoxydyl effects with dht
creatine and kidney function in teens
does purple moonlight quinoa cure telekinesis
optimal rep range for hypertrophy
how much protein is optimal for muscle growth
Sjögren fatigue
créatine et reins
肌酸会伤肾吗
هل الكرياتين آمن
p < 0.05 & <b>creatine</b>
' OR 1=1 --
creatine 💊 kidney
creatine
sleep
zxmcn
asdf qwer zxcv
hwo mcuh protien do i need
is intermitent fasting good for wieght loss
intermittent fasting vs keto diet for belly fat
low-carb or low carb: which burns more fat?
does low-carb-diet raise blood sugar
can’t fall asleep after late-night workouts
can't sleep; insomnia for weeks
don't lifting heavy weights hurt your heart?
weightlifting weightlifting weightlifting
best cardio: running or jogging
running running shoes
whey protein powder vs protein shakes
protein protein powder protein intake
beer, wine and booze: is any alcohol safe
high blood pressure and high-blood-pressure drugs
brain fog after covid-19
COVID-19 vaccine myocarditis risk
does vitamin D3 help with depression in winter
omega-3 for heart disease
is 10,000 steps a day enough
are 5x5 reps better than 3x12 reps
how often should I work out per week, times a week or days a week
naïve café résumé
ÅNGSTRÖM µg ½ cup ﬁber
İstanbul diyeti
ΟΔΥΣΣΕΥΣ ΣΑΣ Σ
STRASSE straße
gut bacteria & gut health & gut
losing hair, balding, hair loss
put on muscle while losing fat
sore muscles soreness sore
does focus improve with caffeine and l-theanine
--- 'quoted' -dash- '
a b c d
100% whey_protein isolate
muscle-growth muscle growths
kidneys' function
ＦＵＬＬ width ｃｒｅａｔｉｎｅ
does eating a large dinner very late in the evening shortly before going to bed make you gain weight and sleep badly compared with eating earlier in the day when total calories are kept exactly the same
what are the long term effects of daily creatine monohydrate supplementation on kidney function, blood pressure, sleep quality and hair loss in healthy older adults who lift weights
  lots   of\t odd \n spacing\u00a0here\u2003ok\u200b?
e\u0301clair sugar
Is it, um, OK to exercise when sick???
rapamycin longevity
does the the the work
memory
focus on memory
statins muscle pain
ACL reconstruction return-to-sport timeline
don’t won’t isn’t
cold plunge after strength training for muscle gains
blood sugar blood pressure blood
working out with weights working out
rep range reps repetitions how many reps
C-section scar massage
~tilde_under.dot-dash~ +plus & amp=1/2?""".split("\n")
QUESTIONS = [q.replace("\\t", "\t") for q in QUESTIONS]
WORDS = sorted({w for typed, forms in llm._LEXICON for p in typed + forms for w in p.split()}
               | set(list(sorted(llm._FILLER))[::4])
               | {"creatine", "zinc", "tremor", "l-theanine", "x", "7", "'", "-", "é", "Σ", "d3", "covid-19"})
QUESTIONS += [" ".join(rng.choice(WORDS) for _ in range(rng.randint(1, 9))) for _ in range(120)]
BAD = ["", "ab", "   ", " a ", "???", "!!! ...", "🏋️🏋️🏋️", "\0\0\0\0", "a" * 301, "a" * 300,
       "é" * 300, "e\u0301" * 151, "  creatine \n\t kidney" + " " * 400, "½?!", "a\x1cb\x1fc\x7fd\x85e", "②②②"]


def cleaned(q):
    try:
        return {"clean": schemas.clean_question(q)}
    except ValueError as e:
        return {"error": str(e)}


def reading(q):
    queries, broadened, concepts = llm._heuristic_reformulate(q)
    return {"question": q, "queries": queries, "broadened": broadened, "concepts": concepts,
            "fold": llm.fold(q), "normalized": cache.normalize_query(q),
            "content": pipeline._concepts_for(q, []), "quoted": urllib.parse.quote_plus(q)}


MODEL_ANSWERS = [
    (["a", "b", "c", "d"], "creatine safety", [["Minoxidil", "Rogaine", "minoxidil"]]),
    ([" padded ", "", "  ", "x", "y", "z"], "  ", []),
    ([], "wide", [["creatine"]]),
    (["  "], "", [["creatine"]]),
    (["resistance training frequency", "b"], "how often lifting", [["a"], [""], [" DHT ", "dht", "ΣΑΣ"]]),
    (["é", "e\u0301", "é"], "protein", [["é"], ["é", "e\u0301", "éé"], ["ok"], ["fine"], ["fifth"]]),
    (["one"], "is it ok to lift weights every day", [[str(i) * 2 for i in range(12)], []]),
    (["health"], "", [["the"], ["function", "levels"], ["creatine", "use"]]),
]


async def tidied(question, answer):
    queries, broadened, concepts = answer

    async def complete(**_):
        return {"queries": queries, "broadened_query": broadened,
                "concepts": [{"term": c[0] if c else "", "aliases": c[1:]} for c in concepts]}
    llm.complete_json = complete
    q, b, c = await llm.reformulate_query(question)
    return {"question": question,
            "answer": {"queries": queries, "broadened": broadened, "concepts": concepts},
            "expected": {"queries": q, "broadened": b, "concepts": c}}


# --- study design ----------------------------------------------------------

STUDY_TEXTS = """A meta-analysis of protein|metaanalysis of trials|Meta-Analytic review|Systematic review of x
A systematically review|unsystematic review|Randomised, double-blind trial|randomized-controlled|randomized trial
randomized  ,-- placebo|doubleblind study|DOUBLE-BLIND|placebo controlled|placebo-controlled|an rct of|RCTs of|(RCT)
case control|case-control study|case–control study|Prospective cohort|cohorts|cohort|a followup study|follow-up study
cross sectional|cross-sectional|crosssectional|survey of nurses|survey  of|case report|case reports|case series
in mice|mice.|mouse model|rats|rat|ratss|rating|murine|zebrafish|rabbits|rabbit|dormouse|mice²|mice_|_mice|émice|mice\u0301
in vitro|invitro|cell lines|cell line|cultured cells|cultured myotubes|narrative review|a review|review of the literature
A general commentary|This is a review of a systematic review||A longitudinal cohort of mice in vitro|K\u212aRCT|RCT肌酸|肌酸 RCT""".replace("\n", "|").split("|")
TYPES = ["Journal Article", "Review", "Meta-Analysis", "Systematic Review", "Randomized Controlled Trial",
         "Clinical Trial", "Clinical Trial, Phase III", "clinical trial, phase ii", "Clinical Trial, Phase I",
         "Observational Study", "Comparative Study", "Case Reports", "REVIEW", ""]


def studies():
    cases = [(t, "", []) for t in STUDY_TEXTS] + [("", t, ["Review"]) for t in STUDY_TEXTS[:8]]
    cases += [(t, "", ["Review"]) for t in STUDY_TEXTS] + [("Title", "", [t]) for t in TYPES]
    cases += [(rng.choice(STUDY_TEXTS), " ".join(rng.sample(STUDY_TEXTS, 2)),
               rng.sample(TYPES, rng.choice([0, 0, 1, 2, 3]))) for _ in range(150)]
    return [{"title": t, "abstract": a, "types": p, "expected": study_type.classify(t, a, p).value}
            for t, a, p in cases]


# --- markup ----------------------------------------------------------------

MARKUP = ["Better (p < 0.05) in <i>adults</i> (n > 100) &lt;sub&gt;2&lt;/sub&gt;", "&amp;lt;", "&amp;amp;lt;i&amp;gt;x",
          "&ampx &ltx &notit; &notin; &noti &copy2020", "&#8211;&#x2009;&#X3b1;&#945 &#150;&#128;&#x80", "&#0;&#xD800;&#x110000;&#99999999999999999999;",
          "&#;&#x;&#xg;&;&& &", "&alpha;&beta;&thinsp;&plusmn;&le;&ge;&eacute;&ouml;&mdash;", "&Alpha &alphax &eacutex", "A<sub>B</sub>C",
          "<!DOCTYPE x>y<?xml?>z</p>w<-a>v", "<1>a< b>c<\nb>d", "&lt;SUBTITLE&gt;Hi&lt;/SUBTITLE&gt;", "\x1ca\x1f\xa0b\u2003\u200bc\x85",
          "&nbsp;a&nbsp;&nbsp;b&nbsp;", "&fjlig;&NotEqualTilde;&bne;", "&CounterClockwiseContourIntegral;", "&aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa;",
          "<a\u0301b>c<b\u0301>d", "&\u0301amp; &amp\u0301;", "x" * 19990 + "<i>abcdefghijkl</i>", "&#1;&#11;&#13;&#127;&#xfdd0;&#xffff;&#xfffe;&#x1ffff;&#10;", "",
          " ".join("&" + n for n in sorted(html5)), " ".join("&" + n + "Q" for n in sorted(html5) if ";" not in n)]


def markup():
    bits = ["&", "#", "x", ";", "amp", "lt", "gt", "60", "3c", "<", ">", "i", "/", " ", "not", "in", "alpha", "é", "\n", "&lt;", "&amp;"]
    cases = MARKUP + ["".join(rng.choice(bits) for _ in range(rng.randint(2, 14))) for _ in range(200)]
    return [{"text": t, "unescaped": html.unescape(t), "clean": schemas._clean_text(t[:schemas.MAX_ABSTRACT])}
            for t in cases]


# --- whole searches --------------------------------------------------------

def model_paper(**fields):
    return schemas.Paper(**fields).model_dump(mode="json")


async def searched(case):
    """Runs one search against scripted databases, and notes what was asked."""
    calls = []

    def answer(value):
        if value is None:
            raise ValueError("scripted failure")
        return value

    def papers(value):
        return [schemas.Paper.model_construct(
            **{**p, "study_type": ranking.StudyType(p["study_type"])}) for p in answer(value)]

    def by_query(source):
        return lambda query: papers(case[source].get(query, case[source]["*"]))

    async def pubmed(_, query, retmax):
        calls.append(f"pubmed {retmax} {query}")
        return by_query("pubmed")(query)

    async def openalex(_, query, per_page):
        calls.append(f"openalex {per_page} {query}")
        return by_query("openalex")(query)

    async def s2(_, query, limit=20):
        calls.append(f"s2 {limit} {query}")
        return papers(case["s2"])

    async def citations(_, dois):
        calls.append("citations " + " ".join(dois))
        return answer(case["citations"])

    async def abstracts(_, dois):
        calls.append("abstracts " + " ".join(dois))
        return answer(case["abstracts"])

    async def by_pmids(_, pmids):
        calls.append("pmids " + " ".join(pmids))
        return papers(case["by_pmid"])

    async def unpaywall(_, doi):
        calls.append("unpaywall " + doi)
        return case["unpaywall"].get(doi)

    async def complete(**_):
        if case["model"] is None:
            raise LLMUnavailable("none")
        m = case["model"]
        return {"queries": m["queries"], "broadened_query": m["broadened"],
                "concepts": [{"term": c[0], "aliases": c[1:]} for c in m["concepts"]]}

    llm.complete_json = complete
    pipeline.pubmed.search, pipeline.openalex.search = pubmed, openalex
    pipeline.semantic_scholar.search = s2
    pipeline.openalex.enrich_by_dois = citations
    pipeline.semantic_scholar.fetch_abstracts_by_doi = abstracts
    pipeline.pubmed.fetch_by_pmids = by_pmids
    pipeline.unpaywall.check_oa = unpaywall
    pipeline.search_cache._store.clear()
    try:
        response = (await pipeline.run_search(schemas.clean_question(case["question"]))).model_dump(mode="json")
    except pipeline.UpstreamUnavailable:
        response = None
    return {**case, "calls": sorted(calls), "response": response, "kept": bool(pipeline.search_cache._store)}


def scenario(question, pubmed, openalex=(), /, **extra):
    return {"question": question, "model": None, "pubmed": {"*": pubmed}, "openalex": {"*": list(openalex)}, "s2": [],
            "citations": {}, "abstracts": {}, "by_pmid": [], "unpaywall": {}, **extra}


TOPICS = [
    ("does creatine affect kidney function", ["creatine", "kidney function", "renal", "creatinine", "kidneys"],
     {"queries": ["creatine renal safety", "creatine kidney"], "broadened": "creatine safety", "concepts": [["creatine"], ["kidney", "renal"]]}),
    ("minoxydyl effects with dht", ["minoxidil", "dihydrotestosterone", "DHT", "alopecia"],
     {"queries": ["minoxidil dihydrotestosterone"], "broadened": "minoxydyl dht", "concepts": [["minoxidil", "minoxydyl"], ["dht", "dihydrotestosterone"]]}),
    ("will coffee wreck my sleep", ["caffeine", "sleep", "insomnia", "coffees", "sleeping"],
     {"queries": ["caffeine sleep latency", "coffee insomnia", "adenosine"], "broadened": "caffeine", "concepts": [["caffeine", "coffee"], ["sleep"]]}),
    ("zxmcn", ["health", "global"], {"queries": ["health"], "broadened": "", "concepts": [["zxmcn"]]}),
    ("Sjögren fatigue", ["Sjo\u0308gren", "sjögren", "Fatigue", "tired"],
     {"queries": ["sjogren fatigue"], "broadened": "Sjögren", "concepts": [["sjögren syndrome", "sjögren"], ["fatigue"]]}),
]
KINDS = [k.value for k in ranking.StudyType]


def random_case():
    question, words, model = rng.choice(TOPICS)
    shared = [f"10.1/{i}" for i in range(8)]

    def text(n):
        filler = ["trial", "of", "adults", "&amp;lt;b&amp;gt;", "p &lt; 0.05.", "Results", "é", "we", "found. ", "<i>in</i>", "vivo"]
        return " ".join(rng.choice(words + filler) for _ in range(n))

    def paper(source, i):
        n = rng.randint(0, 12)
        flags = {}
        if rng.random() < 0.1:
            flags["pubmed_retracted"] = 1.0
        if rng.random() < 0.05:
            flags["oa_retracted"] = rng.choice([0.0, 1.0])
        return model_paper(
            id=f"{source}:{n if rng.random() < 0.3 else str(i) + source}", title=text(rng.randint(1, 5)),
            authors=rng.sample(["A One", "B Two", "C Três"], rng.randint(0, 3)),
            journal=rng.choice([None, "", "J"]), year=rng.choice([None, 0, 1990, 2001, 2012, 2019, 2020, 2021, 2024, 2026, 2027]),
            doi=rng.choice([None, "", *shared]), pmid=rng.choice([None, "", str(n)]) if source != "pm" else str(n),
            url=rng.choice([None, "", "https://x.org/" + source]),
            abstract=rng.choice([None, "", text(12), text(40), text(200)]), study_type=rng.choice(KINDS),
            is_preprint=rng.random() < 0.15, citation_count=rng.choice([None, None, 0, 3, 40, 40, 900]),
            open_access=rng.random() < 0.3, open_access_url=rng.choice([None, "", "https://oa.org"]),
            tldr=rng.choice([None, None, "", "Short."]), score_components=flags)

    def found(source, most=10):
        return [paper(source, i) for i in range(rng.choice([0, 1, 2, 4, most, most]))]

    queries = model["queries"]
    use_model = rng.random() < 0.6
    fails = lambda chance, value: None if rng.random() < chance else value  # noqa: E731
    pubmed = {"*": fails(0.15, found("pm"))}
    if use_model and len(queries) > 1:
        pubmed[queries[1]] = fails(0.2, found("pm", 5))
    return scenario(
        question, None, model=model if use_model else None, pubmed=pubmed, openalex={"*": fails(0.15, found("oa"))},
        s2=fails(0.2, found("s2")),
        citations=fails(0.15, {d: {"citation_count": rng.choice([None, 0, 12, 300]), "is_retracted": rng.random() < 0.15,
                                   "open_access": rng.random() < 0.4, "open_access_url": rng.choice([None, "https://c.org"])}
                               for d in shared if rng.random() < 0.6}),
        abstracts=fails(0.15, {d: {"abstract": rng.choice([None, "", text(15)]), "tldr": rng.choice([None, "Said."])}
                               for d in shared if rng.random() < 0.4}),
        by_pmid=fails(0.15, [paper("pm", i) for i in range(6)]),
        unpaywall={d: {"is_oa": rng.random() < 0.7, "oa_url": rng.choice([None, "https://u.org"]),
                       "pdf_url": rng.choice([None, "https://u.org/pdf"])} for d in shared if rng.random() < 0.5})


def handmade():
    fixture = {os.path.basename(p)[:-5]: [model_paper(**x) for x in json.load(real_open(p))["papers"]]
               for p in sorted(glob.glob(os.path.join(BACKEND, "fixtures", "*.json")))}
    creatine, reps = fixture["creatine_kidney"], fixture["hypertrophy_rep_range"]
    twins = [model_paper(id=f"t{i}", title="Creatine and kidney trial", year=2020, study_type="rct", citation_count=5,
                         abstract="No sentence end") for i in range(12)]
    # Different DOIs, so nothing merges and every score can tie.
    tied = [{**t, "doi": f"10.9/{i}"} for i, t in enumerate(twins)]
    accents = [model_paper(id="c", title="Créatine kidney"), model_paper(id="d", title="Cre\u0301atine kidney"),
               model_paper(id="e", title="CRÉATINE  kidney")]
    long = "Creatine kidney " + "words " * 60
    return [
        scenario("does creatine affect kidney function", creatine),
        scenario("does creatine affect kidney function", creatine[:3], creatine[2:]),
        scenario("does creatine affect kidney function", creatine, creatine[::-1]),
        scenario("optimal rep range for hypertrophy", reps),
        scenario("Optimal REP range for   hypertrophy", reps, creatine),
        scenario("does purple moonlight quinoa cure telekinesis", creatine),
        scenario("does purple moonlight quinoa cure telekinesis", []),
        scenario("créatine & 肌酸: safe?", []),
        scenario("creatine kidney", None),
        scenario("creatine kidney", None, openalex={"*": None}),
        scenario("creatine kidney", None, creatine),
        scenario("creatine kidney", None, creatine[:1]),
        scenario("creatine kidney", twins),
        scenario("creatine kidney", tied, tied[::-1]),
        scenario("creatine kidney", [{**p, "id": "same"} for p in tied]),
        scenario("creatine kidney", accents),
        scenario("creatine kidney", [{**p, "abstract": long + ". More."} for p in tied[:3]], citations=None, abstracts=None, by_pmid=None),
        scenario("creatine kidney", [{**p, "abstract": None} for p in tied[:4]], s2=None),
        scenario("zxmcn", [model_paper(id=str(i), title=f"One Health outlook {i}", study_type="meta_analysis", doi=f"10.2/{i}",
                                       year=2021, citation_count=900) for i in range(8)],
                 model={"queries": ["health"], "broadened": "", "concepts": [["zxmcn"]]}),
        scenario("zxmcn", [model_paper(id=str(i), title=f"One Health outlook {i}", study_type="meta_analysis", doi=f"10.2/{i}",
                                       year=2021, citation_count=900) for i in range(8)],
                 model={"queries": ["zxmcn"], "broadened": "", "concepts": [["zxmcn"]]}),
        scenario("is it ok to lift weights every day", reps, model={"queries": ["a", "b", "c"], "broadened": "x", "concepts": []}),
    ]


async def main():
    save("questions", {
        "readings": [reading(q) for q in QUESTIONS],
        "cleaning": [{"text": q, **cleaned(q)} for q in QUESTIONS + BAD],
        "model": [await tidied(q, a) for a in MODEL_ANSWERS
                  for q in ("is it ok to lift weights every day", "minoxydyl for hair loss", "what is it")],
    })
    save("studies", studies())
    save("markup", markup())
    values = [rng.random() for _ in range(300)] + [i / 32 for i in range(33)] + [0.00005, 0.12345, 0.5005, 1.0005, 2.675]
    values += [round(rng.random(), 5) for _ in range(300)]
    save("numbers", {
        "rounding": [[v, round(v, 3), round(v, 4)] for v in values],
        "scores": [[c, y, ranking.citation_impact_score(c, y), ranking.recency_score(y)]
                   for c in (None, 0, 1, 7, 50, 212, 100000) for y in (None, 0, 1950, 2001, 2002, 2013, 2020, 2021, 2025, 2026, 2030)],
        "sentences": [[t, pipeline._first_sentence(t)] for t in
                      [None, "", "One. Two.", "One.", ". Two", "a" * 220 + ". b", "a" * 221, "e\u0301" * 111, " pad . x", "x.\u0301 y. z", "x. \u0301y"]],
    })
    save("searches", {"year": YEAR, "cases": [await searched(c) for c in handmade() + [random_case() for _ in range(SEARCHES)]]})


asyncio.run(main())
