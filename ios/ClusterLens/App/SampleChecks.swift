#if targetEnvironment(macCatalyst)
import Foundation

// Offline diagnostic for a copied app bundle. Never start AppModel or access
// credentials, network, shared preferences, speech or the user's databases.
enum SampleChecks {
    static func run() throws {
        guard let url = Bundle.main.url(forResource: "cacert", withExtension: "pem"),
              try String(contentsOf: url, encoding: .utf8).contains("BEGIN CERTIFICATE") else {
            throw ClientError.missingCertificateStore
        }
        let expected: [(QueryOperation, String)] = [
            (.aggregate, "Mumbai has 7 orders"), (.countDocuments, "10 orders"),
            (.findOne, "Total is 2150"), (.find, "Showing 3 orders"), (.distinct, "5 cities"),
            (.aggregate, "Average total by city")
        ]
        guard expected.count == AskSample.examples.count else { throw AskProblem.changed }
        for (question, check) in zip(AskSample.examples, expected) {
            let plan = try AskPlan(question, schema: AskSample.schema)
            let answer = try AskAnswer(plan: plan, result: AskSample.run(plan))
            guard !plan.operation.isWrite, plan.operation == check.0, answer.headline == check.1 else {
                throw AskProblem.changed
            }
            print("PASS \(plan.operation.rawValue) · \(answer.headline)")
        }
        do {
            _ = try AskPlan("Delete all orders", schema: AskSample.schema)
            throw AskProblem.changed
        } catch AskProblem.write {
            print("PASS write refusal")
        }
    }
}
#endif
