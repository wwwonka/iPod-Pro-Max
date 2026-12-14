import AppLogic
#if APP_CHECKS
import Foundation
import SwiftCrossUI

struct AudioCheckView: View {
    var path: String
    var body: some View {
        Text("Checking audio…").task {
            let passed = await checkPlatformAudio(path)
            flushLog()
            exit(passed ? 0 : 1)
        }
    }
}
#endif
