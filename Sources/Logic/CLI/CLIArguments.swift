/// The command-line parser and help text shared with its compatibility tests.
public struct CLIArguments {
    public private(set) var positional: [String] = []
    public private(set) var options: [String: String] = [:]
    public private(set) var multiOptions: [String: [String]] = [:]
    public private(set) var flags: Set<String> = []

    public init(_ raw: [String]) {
        public private(set) var i = 0
        let valued: Set<String> = ["--ipod", "--model", "--name", "--role", "--id", "--output"]
        while i < raw.count {
            let a = raw[i]
            if valued.contains(a), i + 1 < raw.count {
                options[a] = raw[i + 1]
                multiOptions[a, default: []].append(raw[i + 1])
                i += 2
            } else if a.hasPrefix("--") {
                flags.insert(a)
                i += 1
            } else {
                positional.append(a)
                i += 1
            }
        }
    }

    public var shouldShowHelp: Bool {
        positional.isEmpty && (flags.contains("--help") || flags.isEmpty)
    }

    public static let usage = """
    ipodpromax — sync a click-wheel iPod from any computer

    USAGE
      ipodpromax list                         iPods currently mounted
      ipodpromax info   [--ipod <path>]       model, capacity, database contents
      ipodpromax sync   <folder> [--ipod <path>] [--remove-unknown] [--no-artwork] [--eject] [--verbose]
                                              puts the music, videos and audiobooks of <folder> on the iPod;
                                              later runs only copy what changed
      ipodpromax eject  [--ipod <path>]       unmounts the iPod so it can be unplugged
      ipodpromax watch                        prints iPods as they are plugged in and removed (Ctrl-C to stop)
      ipodpromax tags   <file>…               tags as iPod Pro Max reads them
      ipodpromax init-sim <folder> [--model <number>] [--name <iPod name>]
                                              makes <folder> look like an iPod, for trying things out
      ipodpromax plugin new <Name> --role <role> [--id <id>]
                                              creates a plug-in skeleton in Plugins/<Name>/
      ipodpromax plugin test <folder> [--offline]
                                              runs conformance checks on a plug-in
      ipodpromax plugin pack <folder> [--output <path>]
                                              packages a plug-in into <Name>-<version>.ippmplugin
      ipodpromax plugin install <file.ippmplugin> [--ipod <path>]
                                              installs a plug-in onto the iPod (or Build/ if none mounted)

      --ipod <path>   the iPod's mount point (/Volumes/IPOD, /run/media/me/IPOD, E:\\) or a folder made by
                      init-sim. Optional when exactly one iPod is mounted.
    """
}
