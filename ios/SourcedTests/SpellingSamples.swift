/// What the spelling check is judged on. The "unseen" lists were written after
/// the check was tuned, so their figures are the honest ones.
enum SpellingSamples {
    static let correct = lines("""
        how much creatine should i take
        is creatine safe for kidneys
        does creatinine go up when taking creatine
        high creatinine levels meaning
        creatine monohydrate vs hcl
        ozempic side effects
        ozempic face
        wegovy vs zepbound
        does mounjaro cause hair loss
        tirzepatide vs semaglutide
        retatrutide results
        retatrutide phase 3
        is berberine nature's ozempic
        berberine vs metformin
        finasteride side effects
        finasteride vs dutasteride
        dutasteride mesotherapy
        topical finasteride and minoxidil
        oral minoxidil heart risk
        trenbolone side effects
        tren cough
        tren and anxiety
        is tren worse than deca
        test and tren cycle
        ssris and weight gain
        do ssris cause emotional blunting
        snris vs ssris
        hiit vs liss for fat loss
        is hiit bad for cortisol
        dht and hair loss
        do dht blockers work
        bpc 157 for tendon injuries
        bpc-157 oral vs injection
        tb-500 safety
        glp-1 muscle loss
        are glp1 agonists safe
        zyn and blood pressure
        are zyns bad for you
        do zyns cause gum recession
        is 400mg of caffeine too much
        l-theanine and caffeine
        5-htp and serotonin
        vitamin d3 and k2
        vitamin b12 deficiency symptoms
        omega-3 for depression
        covid-19 vaccine myocarditis
        long covid treatment
        MTHFR mutation
        ADHD medication and growth
        can adhd meds stunt growth
        LDL vs HDL cholesterol
        does keto raise ldl
        what is a good hrv
        how to improve vo2 max
        zone 2 cardio benefits
        rpe vs rir
        best split for hypertrophy
        full body vs ppl
        how many calories to lose weight
        is tdee accurate
        bmr calculator accuracy
        does ashwagandha lower cortisol
        ashwagandha and thyroid
        rhodiola rosea for fatigue
        lion's mane for memory
        tongkat ali testosterone
        fadogia agrestis safety
        shilajit benefits
        turkesterone vs ecdysterone
        nmn and longevity
        nad+ iv therapy
        resveratrol and aging
        rapamycin for longevity
        metformin for longevity
        apigenin for sleep
        magnesium glycinate vs citrate
        magnesium threonate for sleep
        melatonin dose for adults
        is melatonin addictive
        trazodone for sleep
        zopiclone dependence
        ambien sleepwalking
        benadryl and dementia
        diphenhydramine tolerance
        ibuprofen vs naproxen
        ibuprofen and kidneys
        acetaminophen liver damage
        paracetamol in pregnancy
        aspirin for heart attack prevention
        statins and muscle pain
        rosuvastatin vs atorvastatin
        lisinopril cough
        losartan vs valsartan
        amlodipine swelling
        propranolol for anxiety
        metoprolol and exercise
        clonidine for sleep
        clonazepam vs lorazepam
        xanax withdrawal
        prozac and weight
        zoloft vs lexapro
        escitalopram vs citalopram
        sertraline and alcohol
        fluoxetine half life
        paroxetine withdrawal
        venlafaxine brain zaps
        duloxetine for nerve pain
        bupropion and seizures
        wellbutrin for adhd
        vyvanse vs adderall
        ritalin vs concerta
        modafinil for studying
        lamotrigine rash
        lithium and kidneys
        quetiapine for sleep
        olanzapine weight gain
        aripiprazole akathisia
        ketamine for depression
        esketamine nasal spray
        psilocybin therapy
        mdma for ptsd
        microdosing lsd
        kratom dependence
        cbd oil for pain
        thc and memory
        delta 8 safety
        is vaping worse than smoking
        nicotine pouches heart
        nicotine gum for focus
        accutane and depression
        isotretinoin liver
        tretinoin purging
        retinol vs retinal
        adapalene for wrinkles
        niacinamide and vitamin c
        azelaic acid for rosacea
        hyaluronic acid serum
        benzoyl peroxide benzene
        spironolactone for acne
        doxycycline and sunlight
        amoxicillin and birth control
        azithromycin heart rhythm
        ciprofloxacin tendon rupture
        ivermectin for covid
        paxlovid rebound
        gabapentin vs pregabalin
        tramadol dependence
        naltrexone for alcohol
        low dose naltrexone fibromyalgia
        semaglutide and gastroparesis
        prednisone vs prednisolone
        hydroxyzine vs hydralazine
        levothyroxine and coffee
        does biotin affect lab tests
        fibre and colorectal cancer
        iron deficiency anaemia
        oestrogen and haemorrhoids
        paediatric asthma
        is seed oil inflammatory
        beef tallow vs canola oil
        are seed oils bad
        raw milk benefits
        glyphosate in oats
        microplastics in blood
        cold plunge after lifting
        ice bath vs sauna
        red light therapy for hair
        mouth taping for sleep
        mewing jawline evidence
        looksmaxxing
        do kegels help men
        does edging affect testosterone
        nofap testosterone
        does masturbation lower testosterone
        gyno from finasteride
        pct after sarms
        rad140 liver toxicity
        ostarine vs ligandrol
        mk-677 and insulin
        clenbuterol fat loss
        anavar for women
        dianabol liver
        trt and fertility
        hcg on trt
        enclomiphene vs clomid
        creatine for women over 40
        pcos and inositol
        endometriosis diet
        perimenopause and hrt
        preeclampsia prevention
        does huberman recommend tongkat
        ag1 worth it
        huel every day
        celsius energy drink heart
        diet coke and cancer
        aspartame and the brain
        erythritol blood clots
        sucralose gut bacteria
        nattokinase blood thinner
        egcg liver damage
        psyllium husk cholesterol
        kombucha while pregnant
        sauerkraut histamine
        dont sleep enough
        whats the best time to workout
        gonna start lifting weights
        is 8 hours of sleep necessary
        rotator cuff exercises
        plantar fasciitis stretches
        patellar tendinopathy loading
        gluteal amnesia
        trap bar deadlift vs squat
        nordic curls hamstring injury
        """)

    static let typos: [(typed: String, right: String)] = pairs("""
        minoxydyl > minoxidil
        creatin > creatine
        protien > protein
        ashwaganda > ashwagandha
        ibuprofin > ibuprofen
        melatonine > melatonin
        hypertrofy > hypertrophy
        excercise > exercise
        anxeity > anxiety
        does excercise reduce anxeity > does exercise reduce anxiety
        how much protien for hypertrofy > how much protein for hypertrophy
        does creatin damage your kidnys > does creatine damage your kidneys
        dose melatonine help with slepe > dose melatonin help with sleep
        is ashwaganda safe with ibuprofin > is ashwagandha safe with ibuprofen
        strenght training for women > strength training for women
        does walking help with wieght loss > does walking help with weight loss
        how to lower colesterol > how to lower cholesterol
        cholestrol and eggs > cholesterol and eggs
        high blood presure > high blood pressure
        tyroid problems > thyroid problems
        testosteron and sleep > testosterone and sleep
        testosterone boosters suppliments > testosterone boosters supplements
        best suplements for energy > best supplements for energy
        magnesuim for sleep > magnesium for sleep
        magnesum glycinate > magnesium glycinate
        vitamine d deficency > vitamin d deficiency
        vitamin d deficiancy > vitamin d deficiency
        caffiene and sleep > caffeine and sleep
        cafeine before gym > caffeine before gym
        ozempick side effects > ozempic side effects
        ozempec side effects > ozempic side effects
        semaglutid vs tirzepatide > semaglutide vs tirzepatide
        semiglutide side effects > semaglutide side effects
        tirzepetide dosage > tirzepatide dosage
        finastride hair loss > finasteride hair loss
        finesteride and libido > finasteride and libido
        minoxidill beard > minoxidil beard
        metforman and longevity > metformin and longevity
        berberin for weight loss > berberine for weight loss
        antidepresants and weight > antidepressants and weight
        anti-inflamatory diet > anti-inflammatory diet
        inflamation and sugar > inflammation and sugar
        inflamatory foods > inflammatory foods
        diabetis and fruit > diabetes and fruit
        diebetes symptoms > diabetes symptoms
        insuline resistance > insulin resistance
        insulin resistence > insulin resistance
        carbohydrats at night > carbohydrates at night
        intermittant fasting > intermittent fasting
        intermitent fasting women > intermittent fasting women
        depresion and exercise > depression and exercise
        alchohol and muscle > alcohol and muscle
        alchol and sleep > alcohol and sleep
        is nicotene bad for the brain > is nicotine bad for the brain
        maraijuana and memory > marijuana and memory
        meditaton for stress > meditation for stress
        migrane triggers > migraine triggers
        astma and running > asthma and running
        artheritis diet > arthritis diet
        ostioporosis exercise > osteoporosis exercise
        diarrea treatment > diarrhea treatment
        constapation remedies > constipation remedies
        nausia on ozempic > nausea on ozempic
        fatique after eating > fatigue after eating
        headachs from caffeine > headaches from caffeine
        musle soreness > muscle soreness
        muscel growth > muscle growth
        tesosterone levels > testosterone levels
        estrogin and men > estrogen and men
        cortizol and belly fat > cortisol and belly fat
        colagen for skin > collagen for skin
        collegen powder > collagen powder
        probiotcs for bloating > probiotics for bloating
        antibiotcs and gut > antibiotics and gut
        amoxicilin and alcohol > amoxicillin and alcohol
        acetominophen liver > acetaminophen liver
        tylonol and alcohol > tylenol and alcohol
        adderal and heart > adderall and heart
        sertaline weight gain > sertraline weight gain
        prednisone sideeffects > prednisone sideeffects
        pregnency and coffee > pregnancy and coffee
        menapause symptoms > menopause symptoms
        tumeric benefits > turmeric benefits
        electrolites for running > electrolytes for running
        metabolisim and age > metabolism and age
        is it healty to skip breakfast > is it healthy to skip breakfast
        accupuncture for back pain > acupuncture for back pain
        cardiovasculer disease > cardiovascular disease
        waht helps sleep > what helps sleep
        shoud i stretch before running > should i stretch before running
        """).filter { $0.typed != $0.right }

    static let unseenCorrect = lines("""
        fexaramine and brown fat
        is lecanemab worth it for alzheimers
        donanemab vs lecanemab
        ensifentrine for copd
        does tradipitant stop motion sickness
        resmetirom for fatty liver
        cytisinicline to quit smoking
        elagolix vs relugolix
        zuranolone for postpartum depression
        gepirone sexual side effects
        does urolithin improve mitochondria
        dileucine muscle protein synthesis
        higenamine heart rate
        phenylethylamine and mood
        dynamine vs caffeine
        paraxanthine energy
        is theacrine safe
        sabroxy for focus
        polygala tenuifolia cognition
        magnolia bark sleep
        corydalis for pain
        berberol vs berberine
        calcium alpha-ketoglutarate aging
        dasatinib quercetin senolytic
        trigonelline nad
        ergothioneine mushrooms
        huberzine for memory
        nefazodone vs trazodone
        mebeverine for ibs
        flucloxacillin and paracetamol
        co-codamol dependence
        lercanidipine ankle swelling
        gliclazide hypos
        levosulpiride side effects
        etifoxine anxiety
        bilastine drowsiness
        ebastine vs bilastine
        dapoxetine for premature ejaculation
        lisdex vs dexamfetamine
        is sulforaphane in broccoli sprouts
        stan efferding vertical diet
        dr mike israetel volume landmarks
        layne norton on aspartame
        andrew huberman sleep cocktail
        gary brecka methylation
        does bryan johnson take rapamycin
        ryse vs ghost preworkout
        premier protein vs fairlife
        is olipop good for gut
        poppi soda prebiotic
        does lmnt raise blood pressure
        sit-to-stand desk calories
        meniscus tear without surgery
        osgood-schlatter in teens
        hashimotos and gluten
        ehlers-danlos and exercise
        raynauds and cold plunges
        pots and salt intake
        lipedema vs lymphedema
        does dry needling hurt
        """)

    static let unseenTypos: [(typed: String, right: String)] = pairs("""
        benifits of cold showers > benefits of cold showers
        how to increse testosterone > how to increase testosterone
        does suger cause acne > does sugar cause acne
        is steriods use dangerous > is steroids use dangerous
        best stretchs for back pain > best stretches for back pain
        symtoms of low iron > symptoms of low iron
        hormons and mood > hormones and mood
        metabalism boosters > metabolism boosters
        choclate and migraines > chocolate and migraines
        vegatarian protein sources > vegetarian protein sources
        exercize for seniors > exercise for seniors
        hypertention and salt > hypertension and salt
        parkinsons and exersise > parkinsons and exercise
        ostearthritis knee exercise > osteoarthritis knee exercise
        psorisis diet > psoriasis diet
        excema and milk > eczema and milk
        insomia cures > insomnia cures
        melatonon dose > melatonin dose
        seratonin foods > serotonin foods
        dopamin detox > dopamine detox
        glutamin for gut > glutamine for gut
        citruline for pumps > citrulline for pumps
        beta alinine tingles > beta alanine tingles
        resveritrol wine > resveratrol wine
        curcumen absorption > curcumin absorption
        atorvastatine and grapefruit > atorvastatin and grapefruit
        lisinipril cough > lisinopril cough
        omeprozole long term > omeprazole long term
        gabapentine for nerve pain > gabapentin for nerve pain
        lexipro and alcohol > lexapro and alcohol
        welbutrin and weight > wellbutrin and weight
        vyvance crash > vyvanse crash
        monjaro side effects > mounjaro side effects
        wegovey cost > wegovy cost
        trenbalone cough > trenbolone cough
        propanolol for stage fright > propranolol for stage fright
        spironolactone and potasium > spironolactone and potassium
        tretinion purge > tretinoin purge
        accutaine dryness > accutane dryness
        antihistimines and sleep > antihistamines and sleep
        chronic fatigue syndrom > chronic fatigue syndrome
        breastfeading and caffeine > breastfeeding and caffeine
        concusion recovery > concussion recovery
        cronic pain > chronic pain
        recomended protein intake > recommended protein intake
        effectivness of sauna > effectiveness of sauna
        stregth after 50 > strength after 50
        hamstrng stretches > hamstring stretches
        dehidration headache > dehydration headache
        caloreis in rice > calories in rice
        """)

    /// Other languages, including ones a phone set to English would get.
    static let foreign = lines("""
        la creatina es mala para los riñones
        cuanta proteina debo comer para ganar musculo
        beneficios de la melatonina
        melatonina
        ibuprofeno
        efectos secundarios del ozempic
        como bajar el colesterol
        vitamina d y depresion
        ejercicio para la ansiedad
        dolor de cabeza todos los dias
        combien de proteines par jour
        est-ce que la creatine est dangereuse
        le magnesium aide a dormir
        effets secondaires de la melatonine sur le sommeil
        perte de poids rapide
        wie viel protein am tag
        ist kreatin schlecht fur die nieren
        kreatin nebenwirkungen
        hilft magnesium beim schlafen
        vitamin d mangel symptome
        quanto cafe por dia faz mal
        creatina faz mal para os rins
        dieta para perder peso
        quante proteine al giorno
        la melatonina fa male
        integratori per dormire
        hoeveel eiwit per dag
        is creatine slecht voor je nieren
        hur mycket protein per dag
        czy kreatyna jest bezpieczna
        ile bialka dziennie
        uyku icin melatonin
        креатин и почки
        クレアチンの効果
        """)

    static func lines(_ text: String) -> [String] {
        text.split(separator: "\n").map(String.init)
    }

    static func pairs(_ text: String) -> [(typed: String, right: String)] {
        lines(text).map {
            let pair = $0.components(separatedBy: " > ")
            return (pair[0], pair[1])
        }
    }
}
