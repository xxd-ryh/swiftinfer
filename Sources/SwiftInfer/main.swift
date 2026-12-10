import Foundation
import SwiftInfer
import SwiftInferHTTP

// swiftinfer - embeddable MLX inference for Apple Silicon.
// Commands: serve | pull | ls | rm | bench | version

let arguments = Array(CommandLine.arguments.dropFirst())

func usage() {
    print("""
    swiftinfer - the MLX inference SDK + server for Apple Silicon

    USAGE:
        swiftinfer serve [--model <id|alias>] [--port <n>] [--engine mock|mlx]
        swiftinfer pull <model>          # alias (qwen3:1.7b) or mlx-community id
        swiftinfer ls                    # downloaded models
        swiftinfer rm <model>            # remove a model
        swiftinfer bench [--model <id>] [--runs <n>] [--max-tokens <n>]
        swiftinfer version

    EXAMPLES:
        swiftinfer serve --engine mock   # verify the API in one minute, no model
        swiftinfer pull qwen3:1.7b
        swiftinfer serve --model qwen3:1.7b

    Docs: https://github.com/xxd-ryh/swiftinfer
    """)
}

func argValue(_ name: String, _ args: [String]) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

@MainActor
func run() async {
    guard let command = arguments.first else {
        usage()
        exit(2)
    }
    let rest = Array(arguments.dropFirst())

    switch command {
    case "serve":
        await ServeCommand.run(rest)
    case "pull":
        guard let model = rest.first else {
            print("usage: swiftinfer pull <model>")
            exit(2)
        }
        await PullCommand.run(model)
    case "ls":
        let models = ModelStore.list()
        if models.isEmpty {
            print("no models downloaded yet - try: swiftinfer pull qwen3:0.6b")
        } else {
            print("cached models:")
            models.forEach { print("  \($0)") }
        }
    case "rm":
        guard let model = rest.first else {
            print("usage: swiftinfer rm <model>")
            exit(2)
        }
        do {
            if try ModelStore.remove(model) {
                print("removed: \(ModelRegistry.resolve(model))")
            } else {
                print("not found in cache: \(ModelRegistry.resolve(model))")
            }
        } catch {
            print("error: \(error.localizedDescription)")
            exit(1)
        }
    case "bench":
        await BenchCommand.run(rest)
    case "version", "--version", "-v":
        print("swiftinfer 0.1.0")
    case "help", "--help", "-h":
        usage()
    default:
        print("unknown command: \(command)\n")
        usage()
        exit(2)
    }
}

await run()
