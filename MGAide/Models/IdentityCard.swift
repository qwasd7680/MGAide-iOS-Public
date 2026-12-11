import Foundation
import SwiftData

@Model
final class UserInfoEntity {
	@Attribute(.unique) var uid: Int
	var nickname: String
	var avatar: String
	var role: Int
	var status: Int
	var exp: Int
	var contribution: Int
	var sign: String
	var auth: Int
	var authentication: String
	var location: String
	var isp: String
	var sex: Int
	var birthday: Int64
	var updatedAt: Date

	init(uid: Int, nickname: String, avatar: String, role: Int, status: Int, exp: Int, contribution: Int,
		 sign: String, auth: Int, authentication: String, location: String, isp: String, sex: Int, birthday: Int64, updatedAt: Date = .now) {
		self.uid = uid; self.nickname = nickname; self.avatar = avatar; self.role = role; self.status = status
		self.exp = exp; self.contribution = contribution; self.sign = sign; self.auth = auth; self.authentication = authentication
		self.location = location; self.isp = isp; self.sex = sex; self.birthday = birthday; self.updatedAt = updatedAt
	}

	convenience init(from info: UserInfo, updatedAt: Date = .now) {
		self.init(uid: info.uid, nickname: info.nickname, avatar: info.avatar, role: info.role, status: info.status,
				  exp: info.exp, contribution: info.contribution, sign: info.sign, auth: info.auth,
				  authentication: info.authentication, location: info.location, isp: info.isp,
				  sex: info.sex, birthday: info.birthday, updatedAt: updatedAt)
	}

	func update(from info: UserInfo) {
		nickname = info.nickname; avatar = info.avatar; role = info.role; status = info.status
		exp = info.exp; contribution = info.contribution; sign = info.sign; auth = info.auth
		authentication = info.authentication; location = info.location; isp = info.isp
		sex = info.sex; birthday = info.birthday; updatedAt = .now
	}
}

struct UserInfoResponse: Codable { let code: Int, info: UserInfo }

struct UserInfo: Codable, Identifiable {
	let uid: Int
	let nickname, avatar: String
	let role, status, exp, contribution: Int
	let sign: String, auth: Int
	let authentication, location, isp: String
	let sex: Int, birthday: Int64
	var id: Int { uid }
}

extension UserInfo {
	init(from decoder: Decoder) throws {
		let v = try decoder.container(keyedBy: CodingKeys.self)
		uid = try v.decode(Int.self, forKey: .uid)
		nickname = try v.decode(String.self, forKey: .nickname)
		avatar = try v.decodeIfPresent(String.self, forKey: .avatar) ?? ""
		role = try v.decodeIfPresent(Int.self, forKey: .role) ?? 0
		status = try v.decodeIfPresent(Int.self, forKey: .status) ?? 0
		exp = try v.decodeIfPresent(Int.self, forKey: .exp) ?? 0
		contribution = try v.decodeIfPresent(Int.self, forKey: .contribution) ?? 0
		sign = try v.decodeIfPresent(String.self, forKey: .sign) ?? ""
		auth = try v.decodeIfPresent(Int.self, forKey: .auth) ?? 0
		authentication = try v.decodeIfPresent(String.self, forKey: .authentication) ?? ""
		location = try v.decodeIfPresent(String.self, forKey: .location) ?? ""
		isp = try v.decodeIfPresent(String.self, forKey: .isp) ?? ""
		sex = try v.decodeIfPresent(Int.self, forKey: .sex) ?? 0
		birthday = try v.decodeIfPresent(Int64.self, forKey: .birthday) ?? 0
	}
}
