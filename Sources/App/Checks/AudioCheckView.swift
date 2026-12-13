import DefaultBackend
import DeviceKit
import Foundation
import iPodKit
import MediaKit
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
