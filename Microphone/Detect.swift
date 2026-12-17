import Foundation
import IOKit

func remote(_ row: [String: Any]) -> String? {
    guard row["VendorID"] as? Int == 76, row["ProductID"] as? Int == 789,
          row["Transport"] as? String == "Bluetooth Low Energy",
          let address = row["DeviceAddress"] as? String,
          address.range(of: "^[0-9a-fA-F]{2}([:-][0-9a-fA-F]{2}){5}$", options: .regularExpression) != nil else { return nil }
    return address.uppercased().replacingOccurrences(of: "-", with: ":")
}

if CommandLine.arguments.contains("--test") {
    var row: [String: Any] = ["VendorID":76, "ProductID":789, "DeviceAddress":"02-00-00-00-00-01", "Transport":"Bluetooth Low Energy"]
    precondition(remote(row) == "02:00:00:00:00:01")
    row["ProductID"] = 1
    precondition(remote(row) == nil)
    print("Detection tests passed")
    exit(0)
}
var iterator: io_iterator_t = 0
guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) == KERN_SUCCESS else { exit(2) }
defer { IOObjectRelease(iterator) }
var found = Set<String>()
while true {
    let entry = IOIteratorNext(iterator)
    if entry == 0 { break }
    defer { IOObjectRelease(entry) }
    var row: [String: Any] = [:]
    for key in ["VendorID","ProductID","Transport","DeviceAddress"] {
        row[key] = IORegistryEntryCreateCFProperty(entry,key as CFString,kCFAllocatorDefault,0)?.takeRetainedValue()
    }
    if let address = remote(row) { found.insert(address) }
}
guard found.count == 1, let address = found.first else {
    fputs("Connect exactly one third generation Siri Remote.\n", stderr)
    exit(1)
}
FileHandle.standardOutput.write(try JSONEncoder().encode(["remoteAddress":address]))
