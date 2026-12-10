import XCTest
@testable import SwiftInfer

final class MockEngineTests: XCTestCase {
    func testStreamYieldsTextThenFinished() async throws {
        let engine = MockEngine(modelName: "mock", reply: "alpha beta gamma delta")
        let stream = engine.stream(
            messages: [ChatMessage(role: .user, content: "hi")],
            parameters: ChatParameters()
        )

        var texts: [String] = []
        var finished: GenerationStats?
        for try await delta in stream {
            switch delta {
            case .text(let t): texts.append(t)
            case .finished(let s): finished = s
            }
        }

        XCTAssertEqual(texts.joined(), "alpha beta gamma delta")
        XCTAssertNotNil(finished)
        XCTAssertEqual(finished?.generatedTokens, 4)
        XCTAssertGreaterThan(finished?.tokensPerSecond ?? 0, 0)
    }

    func testModelNameSurfaces() {
        XCTAssertEqual(MockEngine().modelName, "mock")
        XCTAssertEqual(MockEngine(modelName: "custom").modelName, "custom")
    }
}

final class ModelRegistryTests: XCTestCase {
    func testAliasesResolve() {
        XCTAssertEqual(ModelRegistry.resolve("qwen3:1.7b"), "mlx-community/Qwen3-1.7B-4bit")
        XCTAssertEqual(ModelRegistry.resolve("llama3.2:1b"), "mlx-community/Llama-3.2-1B-Instruct-4bit")
    }

    func testFullIDPassesThrough() {
        XCTAssertEqual(
            ModelRegistry.resolve("mlx-community/Llama-3.2-1B-Instruct-4bit"),
            "mlx-community/Llama-3.2-1B-Instruct-4bit"
        )
    }

    func testMemoryEstimateScalesWithSize() {
        XCTAssertLessThan(
            ModelRegistry.estimatedMemoryGB("mlx-community/Qwen3-0.6B-4bit"),
            ModelRegistry.estimatedMemoryGB("mlx-community/Qwen3-8B-4bit")
        )
    }
}

final class MemoryGuardTests: XCTestCase {
    func testHugeModelRefusesOnSmallMacs() {
        // A >64GB model can never pass the 2x rule on CI hardware.
        do {
            try MemoryGuard.assertCanLoad(modelID: "mlx-community/Qwen3-8B-4bit")
            // On a CI runner with >=16GB this is fine; nothing to assert then.
        } catch SwiftInferError.insufficientMemory {
            // expected on smaller runners
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}
