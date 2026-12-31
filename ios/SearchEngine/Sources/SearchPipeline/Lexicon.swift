/// Everyday wording mapped to the literature's, for when no model is reachable.
/// The first paper form goes into the database query. All of them count when
/// judging whether a paper is on topic.
let lexicon: [(typed: [String], paperForms: [String])] = [
    // Training
    (["muscle growth", "building muscle", "build muscle", "gain muscle",
      "gaining muscle", "muscle gain", "muscle gains", "grow muscle",
      "muscle building", "bigger muscles", "put on muscle", "hypertrophy"],
     ["muscle hypertrophy", "hypertrophy", "muscle mass", "lean mass",
      "fat-free mass", "muscle growth", "muscle protein synthesis"]),
    (["lift weights", "lifting weights", "weight lifting", "weightlifting",
      "weight training", "strength training", "working out with weights",
      "resistance training", "lifting"],
     ["resistance training", "resistance exercise", "strength training",
      "weight training", "weightlifting"]),
    (["every day", "everyday", "daily", "how often", "times a week",
      "times per week", "days a week"],
     ["frequency", "daily", "per week", "weekly"]),
    (["rep range", "how many reps", "reps", "repetitions"],
     ["repetition", "repetitions", "training load", "loading"]),
    (["sore muscles", "muscle soreness", "soreness", "sore"],
     ["muscle soreness", "delayed onset muscle soreness", "doms",
      "muscle damage"]),
    (["work out", "working out", "workout", "workouts", "exercise",
      "exercising"],
     ["exercise", "training", "physical activity"]),
    (["cardio", "running", "jogging"],
     ["aerobic exercise", "endurance training", "running", "aerobic training"]),
    // Nutrition
    (["protein powder", "protein shake", "protein shakes", "whey"],
     ["protein supplementation", "whey protein", "whey", "protein supplement"]),
    (["protein intake", "protein"],
     ["protein intake", "dietary protein", "protein supplementation",
      "protein ingestion", "protein"]),
    (["coffee", "caffeine"], ["caffeine", "coffee"]),
    (["alcohol", "drinking", "booze", "beer", "wine"],
     ["alcohol consumption", "alcohol", "ethanol"]),
    (["intermittent fasting", "fasting"],
     ["intermittent fasting", "time-restricted eating", "fasting"]),
    (["keto", "keto diet", "low carb", "low-carb"],
     ["ketogenic diet", "ketogenic", "low-carbohydrate", "carbohydrate-restricted"]),
    // Body and health
    (["weight loss", "lose weight", "losing weight"],
     ["weight loss", "body weight", "body mass", "weight reduction"]),
    (["fat loss", "lose fat", "losing fat", "burn fat", "belly fat"],
     ["fat loss", "fat mass", "body composition", "adiposity", "visceral fat"]),
    (["kidney function", "kidney damage", "kidneys", "kidney"],
     ["kidney function", "renal function", "kidney", "renal", "nephrotoxicity"]),
    (["heart health", "heart disease", "heart attack", "heart"],
     ["cardiovascular disease", "cardiovascular", "cardiac", "heart disease",
      "coronary"]),
    (["high blood pressure", "blood pressure"],
     ["blood pressure", "hypertension"]),
    (["blood sugar"], ["blood glucose", "glycemic control", "glycaemic", "glucose"]),
    (["fall asleep", "falling asleep", "sleep quality", "sleeping", "sleep",
      "insomnia"],
     ["sleep", "sleep quality", "insomnia", "sleep latency"]),
    (["gut health", "gut bacteria", "gut"],
     ["gut microbiome", "gut microbiota", "intestinal"]),
    (["hair loss", "losing hair", "balding"],
     ["hair loss", "alopecia", "androgenetic alopecia"]),
    (["memory", "brain fog", "focus"],
     ["cognitive function", "cognition", "cognitive", "memory", "attention"]),
]

/// The lexicon's longer phrases, longest first.
let lexiconPhrases: [(typed: String, names: [String])] = lexicon
    .flatMap { entry in entry.typed.filter { $0.contains(" ") }.map { ($0, entry.paperForms) } }
    .sorted { ($1.0.count, $0.0) < ($0.0.count, $1.0) }

/// Words that say how something was asked, not what about. PubMed wants every
/// term present, so one stray word like "wreck" can empty a good search.
let filler = words("""
    a an the and or but if of for to in on at by with from as is are am be
    was were been do does did can could will would should may might must i
    me my we our you your it its this that these those there he she they
    what which who when where why how much many more most less least any
    some every all about into than then so just really actually very too
    ok okay safe good bad best better worse worst optimal ideal enough
    right wrong lose losing need needed get getting take taking make makes making have
    has having work works help helps affect affects effect effects cause
    causes hurt hurts harm harmful wreck wrecks ruin ruins mess up
    increase increases improve improves reduce reduces person people
    someone day days not no don't doesn't isn't can't won't
    """)

/// Words that say nothing about a paper's topic. The later lines are in the
/// title of almost any clinical paper: counting "function" let a catalog of
/// kidney genetics pass for a paper on creatine and kidney function.
let stopwords = words("""
    what is the does do for of a an how much
    many best should i my to are can will affect
    effect effects good bad any and or on in with
    have has it its be there when why which from
    function functions level levels health outcome outcomes
    risk risks benefit benefits impact role use uses
    associated association study studies review reviews
    people adults humans human patients treatment therapy
    """)

private func words(_ list: String) -> Set<String> {
    Set(list.split(whereSeparator: \.isWhitespace).map(String.init))
}
