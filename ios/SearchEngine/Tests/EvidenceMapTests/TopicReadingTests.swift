import Testing
@testable import EvidenceMap

@Test(arguments: [
    ("does magnesium help sleep", "magnesium", "sleep", true),
    ("best time for creatine and memory", "creatine", "memory", true),
    ("Does Vitamin D3 help with depression?", "vitamin d", "depression", false),
    ("zinc for a cold", "zinc", "colds", false),
    ("does fish oil lower blood pressure", "omega-3", "blood pressure", false),
    ("does strength training help sleep", "strength training", "sleep", true),
    ("can keto help me lose weight", "ketogenic diet", "weight", false),
    ("does creatine build muscle", "creatine", "muscle", true),
])
func readsATopic(question: String, treatment: String, outcome: String, higherIsBetter: Bool) throws {
    let topic = try #require(evidenceTopic(for: question))
    #expect(topic.treatment == treatment)
    #expect(topic.outcome == outcome)
    #expect(topic.higherIsBetter == higherIsBetter)
    #expect(topic.treatmentWords.contains(treatment) && topic.outcomeWords.contains(outcome))
}

@Test(arguments: [
    "is magnesium safe", "how to sleep better", "does sleep affect memory", "magnesium or melatonin for sleep",
    "does magnesium deficiency cause insomnia", "creatine for memory and strength", "what is the capital of France", "",
])
func doesNotGuessATopic(question: String) {
    #expect(evidenceTopic(for: question) == nil)
}

@Test func topicWordsIncludeWhatPapersSay() throws {
    let topic = try #require(evidenceTopic(for: "does magnesium help sleep"))
    #expect(topic.outcomeWords.contains("insomnia"))
    #expect(topic.outcomeWords.allSatisfy { $0 == $0.lowercased() })
    #expect(Set(topic.outcomeWords).count == topic.outcomeWords.count)
}
