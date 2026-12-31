import XCTest
@testable import PaperSources

final class MeaningParsingTests: XCTestCase {
    func testNamesAndHeadings() {
        let found = PubMed.meaning(of: "hair loss",
            #""alopecia"[MeSH Terms] OR "alopecia"[All Fields] OR ("hair"[All Fields] AND "loss"[All Fields]) OR "hair loss"[All Fields]"#)
        XCTAssertEqual(found.names, ["hair loss", "alopecia"])
        XCTAssertEqual(found.headings, ["alopecia"])
        XCTAssertEqual(PubMed.meaning(of: "usage", #""usage"[All Fields] OR "usages"[All Fields]"#).headings, [])
    }

    func testTopicsAndAnimals() throws {
        func paper(_ headings: String) throws -> String {
            """
            <PubmedArticleSet><PubmedArticle><MedlineCitation><PMID>1</PMID><Article><ArticleTitle>T</ArticleTitle>\
            <PublicationTypeList><PublicationType>Comparative Study</PublicationType></PublicationTypeList></Article>\
            <MeshHeadingList>\(headings)</MeshHeadingList></MedlineCitation></PubmedArticle></PubmedArticleSet>
            """
        }
        let animals = #"<MeshHeading><DescriptorName MajorTopicYN="N">Animals</DescriptorName></MeshHeading>"#
        let creatine = #"<MeshHeading><DescriptorName MajorTopicYN="N">Creatine</DescriptorName><QualifierName MajorTopicYN="Y">pharmacology</QualifierName></MeshHeading>"#
        let humans = animals.replacingOccurrences(of: "Animals", with: "Humans")
        let rats = try PubMed.papers(in: Data(paper(animals + creatine).utf8))[0]
        XCTAssertEqual(rats.studyType, .animal)
        XCTAssertEqual(rats.subjects, ["Animals", "Creatine"])
        XCTAssertEqual(rats.mainSubjects, ["Creatine"])
        XCTAssertEqual(try PubMed.papers(in: Data(paper(animals + humans).utf8))[0].studyType, .cohort)
    }
}
