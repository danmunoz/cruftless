import CruftlessAgentClient
import CruftlessAgentProtocol
import Foundation

#if DEBUG
    let socketVariant = AgentSocketVariant.debug
#else
    let socketVariant = AgentSocketVariant.release
#endif

signal(SIGPIPE, SIG_IGN)

let environment = CLIEnvironment.live(
    variant: socketVariant,
    skill: BundleSkillSource(),
    clientVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
)
let code = await CruftlessCLI.run(arguments: Array(CommandLine.arguments.dropFirst()), environment: environment)
exit(code)
