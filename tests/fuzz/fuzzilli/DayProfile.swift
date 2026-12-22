import Foundation

private let forceCollection = CodeGenerator("ForceCollectionGenerator") { b in
    let gc = b.createNamedVariable(forBuiltin: "gc")
    b.callFunction(gc, withArgs: probability(0.5) ? [] : [b.loadBool(Bool.random())])
}

let dayProfile = Profile(
    processArgs: { _ in ["--reprl"] },
    processArgsReference: nil,
    processEnv: [:],
    maxExecsBeforeRespawn: 5000,
    timeout: Timeout.value(1000),
    codePrefix: "",
    codeSuffix: "",
    ecmaVersion: ECMAScriptVersion.es6,
    startupTests: [
        ("fuzzilli('FUZZILLI_PRINT', 'test')", .shouldSucceed),
        ("gc(); gc(true); gc(false)", .shouldSucceed),
        ("throw 1", .shouldNotCrash),
        ("fuzzilli('FUZZILLI_CRASH', 0)", .shouldCrash),
        ("fuzzilli('FUZZILLI_CRASH', 1)", .shouldCrash),
        ("fuzzilli('FUZZILLI_CRASH', 2)", .shouldCrash),
    ],
    additionalCodeGenerators: [(forceCollection, 10)],
    additionalProgramTemplates: WeightedList<ProgramTemplate>([]),
    disabledCodeGenerators: ["BuiltinTemporalGenerator", "BuiltinIntlGenerator"],
    disabledMutators: [],
    additionalBuiltins: ["gc": .function([.opt(.boolean)] => .undefined)],
    additionalObjectGroups: [],
    additionalEnumerations: [],
    additionalOptionsBags: [],
    optionalPostProcessor: nil
)
