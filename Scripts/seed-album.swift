// This program is only run on macOS by test-bridge.sh --album.
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

struct Invitation: Decodable { let code: String }

guard CommandLine.arguments.count == 2 else { fatalError("Specify the output file.") }
let raw = FileHandle.standardInput.readDataToEndOfFile()
let invite = try JSONDecoder().decode(Invitation.self, from: raw)
guard invite.code.hasPrefix("LM1|127.0.0.1:") else { fatalError("Not a loopback test code.") }
let filter = CIFilter.qrCodeGenerator()
filter.message = Data(invite.code.utf8)
filter.correctionLevel = "M"
guard let qr = filter.outputImage else { fatalError("Failed to create test code.") }
let image = qr.composited(over: CIImage(color: .white))
    .cropped(to: qr.extent.insetBy(dx: -4, dy: -4))
    .transformed(by: CGAffineTransform(scaleX: 10, y: 10))
try CIContext().writePNGRepresentation(of: image, to: URL(fileURLWithPath: CommandLine.arguments[1]),
                                        format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
