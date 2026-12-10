import Foundation
import SwiftInfer
import SwiftInferHTTP

/// `swiftinfer serve` - one binary, one OpenAI-compatible endpoint.
enum ServeCommand {
    static func run(_ args: [String]) async {
        let port = UInt16(argValue("--port", args) ?? "8080") ?? 8080
        let engineKind = (argValue("--engine", args) ?? "mlx").lowercased()
        let modelArg = argValue("--model", args)

        let engine: ChatEngine
        switch engineKind {
        case "mock":
            engine = MockEngine()
        case "mlx":
            #if canImport(MLXLLM)
            let modelID = modelArg ?? "qwen3:1.7b"
            let resolved = ModelRegistry.resolve(modelID)
            print("loading \(resolved) (mlx-community 4-bit)...")
            do {
                engine = try await MLXEngine.load(modelID) { fraction in
                    // single-line progress so terminal output stays clean
                    print("\rdownloading: \(Int(fraction * 100))%", terminator: "")
                }
                print("\rloaded: \(engine.modelName)      ")
            } catch {
                print("\n\(error.localizedDescription)")
                exit(1)
            }
            #else
            print("the MLX backend requires macOS on Apple Silicon (this build has MLX compiled out)")
            print("try: swiftinfer serve --engine mock")
            exit(2)
            #endif
        default:
            print("unknown engine '\(engineKind)' (mock | mlx)")
            exit(2)
        }

        let server = HTTPServer { request in
            await OpenAIHandler(engine: engine).route(request)
        }

        do {
            let bound = try await server.start(port: port)
            print("""
            swiftinfer listening on http://127.0.0.1:\(bound)

              model:   \(engine.modelName)
              test:    curl http://127.0.0.1:\(bound)/v1/models

              openai:  base_url = "http://127.0.0.1:\(bound)/v1"  (any OpenAI SDK)
            """)
            // Park until signalled.
            while true {
                try await Task.sleep(for: .seconds(3600))
            }
        } catch {
            print("failed to start server: \(error.localizedDescription)")
            exit(1)
        }
    }

    static func argValue(_ name: String, _ args: [String]) -> String? {
        guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
        return args[index + 1]
    }
}

/// `swiftinfer pull <model>`
enum PullCommand {
    static func run(_ model: String) async {
        let resolved = ModelRegistry.resolve(model)
        print("pulling \(resolved)...")
        do {
            let url = try await ModelStore.pull(model) { fraction in
                print("\rdownloading: \(Int(fraction * 100))%", terminator: "")
            }
            print("\nstored at \(url.path)")
        } catch {
            print("\n\(error.localizedDescription)")
            exit(1)
        }
    }
}

/// `swiftinfer bench` - the PRD's honesty gate: reproducible numbers or none.
enum BenchCommand {
    static func run(_ args: [String]) async {
        #if !canImport(MLXLLM)
        print("bench requires the MLX backend (macOS on Apple Silicon); this build has MLX compiled out")
        exit(2)
        #else
        let modelID = argValue("--model", args) ?? "qwen3:0.6b"
        let runs = Int(argValue("--runs", args) ?? "3") ?? 3
        let maxTokens = Int(argValue("--max-tokens", args) ?? "128") ?? 128

        let resolved = ModelRegistry.resolve(modelID)
        print("bench: \(resolved), \(runs) run(s), max \(maxTokens) tokens")

        do {
            let engine = try await MLXEngine.load(modelID)
            let messages = [
                ChatMessage(role: .system, content: "You are a helpful assistant. Be concise."),
                ChatMessage(role: .user, content: "Write a short paragraph about the Swift programming language."),
            ]
            let parameters = ChatParameters(temperature: 0.7, maxTokens: maxTokens)

            print("""
            \nrun  ttft(s)  tokens  tok/s
            ---  -------  ------  -----
            """)

            for run in 1...max(1, runs) {
                var stats: GenerationStats?
                let stream = engine.stream(messages: messages, parameters: parameters)
                for try await delta in stream {
                    if case .finished(let s) = delta { stats = s }
                }
                guard let s = stats else { continue }
                print(String(format: "%3d  %7.2f  %6d  %5.1f", run, s.timeToFirstToken, s.generatedTokens, s.tokensPerSecond))
            }

            print("""
            \nReproduce with:
              swiftinfer bench --model \(modelID) --runs \(runs) --max-tokens \(maxTokens)
            Publish results (machine, macOS version) in a PR to docs/BENCHMARKS.md.
            """)
        } catch {
            print("\(error.localizedDescription)")
            exit(1)
        }
        #endif
    }
}
