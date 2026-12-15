import AppLogic
import Testing

struct CLIArgumentsTests {
    @Test func preservesRepeatedOptionsAndSingleValueLookup() {
        let args = CLIArguments(["plugin", "new", "Demo", "--role", "share", "--offline", "--role", "resolver"])
        #expect(args.positional == ["plugin", "new", "Demo"])
        #expect(args.options["--role"] == "resolver")
        #expect(args.multiOptions["--role"] == ["share", "resolver"])
        #expect(args.flags == ["--offline"])
    }

    @Test func preservesMissingValuesAndFlagShapedOptionValues() {
        let args = CLIArguments(["info", "--ipod", "--verbose", "--output"])
        #expect(args.positional == ["info"])
        #expect(args.options["--ipod"] == "--verbose")
        #expect(args.flags == ["--output"])
    }

    @Test func onlyShowsHelpForEmptyInvocationOrExplicitHelpWithoutCommand() {
        #expect(CLIArguments([]).shouldShowHelp)
        #expect(CLIArguments(["--unknown", "--help"]).shouldShowHelp)
        #expect(!CLIArguments(["--unknown"]).shouldShowHelp)
        #expect(!CLIArguments(["list", "--help"]).shouldShowHelp)
    }
}
