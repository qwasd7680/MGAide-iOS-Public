import Foundation

struct MaterialItem: Codable, Identifiable, Hashable {
	let index: Int
	let title: String
	let tips: String?
	let url: String
	
	var id: Int { index }
	
	var fileExtension: String {
		URL(string: url)?.pathExtension.isEmpty == false
			? URL(string: url)!.pathExtension
			: "mp3"
	}
	
	var sanitizedFileName: String {
		let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
		return title.components(separatedBy: invalid).joined()
	}
}
