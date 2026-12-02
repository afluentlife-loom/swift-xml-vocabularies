import Foundation
import XPathDevice

// xpath-device-run CASES.json [ANSWERS.json]: the device engine over the
// oracle's file of cases (plan-0011 S3), by the same calls the JNI
// bridge makes. Answers to stdout without a second argument.
let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: xpath-device-run CASES.json [ANSWERS.json]\n".utf8))
    exit(2)
}
let cases = try String(contentsOfFile: arguments[1], encoding: .utf8)
let answers = DeviceEngine.shared.runCases(cases)
if arguments.count >= 3 {
    try answers.write(toFile: arguments[2], atomically: true, encoding: .utf8)
} else {
    print(answers)
}
