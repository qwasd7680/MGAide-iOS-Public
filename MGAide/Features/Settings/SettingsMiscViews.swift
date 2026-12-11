import SwiftUI
import UIKit

private struct LegalDocumentView: View {
	let title: LocalizedStringKey
	let sections: [(LocalizedStringKey, LocalizedStringKey)]
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 0) {
				ForEach(sections.indices, id: \.self) { index in
					Text(sections[index].0).font(.system(size: 16, weight: .bold)).foregroundStyle(.primary).padding(.bottom, 6)
					Text(sections[index].1).font(.system(size: 14)).foregroundStyle(.secondary).lineSpacing(4)
					if index < sections.count - 1 { Divider().padding(.vertical, 14) }
				}
			}
			.padding(18).frame(maxWidth: .infinity, alignment: .leading)
			.background(Color(.secondarySystemGroupedBackground))
			.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
			.padding(.horizontal, 16).padding(.vertical, 12)
		}
		.themedPageBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
	}
}

struct TermsOfServiceView: View {
	var body: some View {
		LegalDocumentView(title: "软件使用条款", sections: [
			("1、适用范围", "MG Aide 提供本地音乐浏览与播放、收藏与列表管理、名片交换、资源查看等功能。使用本软件即表示你已阅读并同意本条款。"),
			("2、免费与用途", "本软件无任何强制性收费内容，你可以免费获取并使用。本软件仅供学习交流、科研等非商业性质用途，请勿将本软件用于商业目的。"),
			("3、功能与权限", "为实现特定功能，应用可能请求系统权限：\n• 蓝牙：用于发现附近设备并交换名片\n• 相机：用于扫码传递名片\n• 通知：用于播放控制与提醒\n你可以拒绝或在系统设置中撤回授权；撤回后相关功能可能受限。"),
			("4、网络与第三方服务", "当你使用在线内容或账号功能时，会产生必要的网络请求。例如：\n• 在线音乐列表与封面：从 CDN 获取资源数据\n• 账号系统：登录/登出与用户信息查询\n上述服务的可用性、稳定性与合规性由对应服务提供方与网络环境决定。"),
			("5、用户内容与责任", "你对自己导入/选择/收藏的内容负责。请确保你拥有相关内容的合法使用权。"),
			("6、免责声明与风险提示", "本软件按“现状”提供，不保证与所有操作系统或硬件设备兼容。由于设备环境、系统限制、网络波动或第三方服务变化导致的功能异常、通知延迟、信息或数据丢失等，在法律允许范围内，开发者不承担由此产生的间接损失。"),
			("7、条款更新", "我们可能在版本更新时调整条款内容。更新后继续使用视为接受变更。")
		])
	}
}

struct PrivacyPolicyView: View {
	var body: some View {
		LegalDocumentView(title: "隐私协议", sections: [
			("1、我们收集什么信息", "MG Aide 以本地功能为主，不会在后台主动收集与上传你的个人信息。为了实现你主动使用的功能，应用可能在本机处理以下数据：\n• 播放与收藏数据、列表与排序偏好\n• 名片资料（卡面样式、居住地、联系方式、个性留言）\n• 交换记录（对方名片、交换时间）\n• 登录状态与必要的网络会话信息（用于你主动使用的在线功能）"),
			("2、权限说明", "• 蓝牙：用于发现附近设备并交换名片；蓝牙仅在设备发现与连接期间使用，不会持续扫描\n• 相机：用于扫码传递名片\n• 通知：用于播放控制与提醒\n你可以随时在系统设置撤回授权。"),
			("3、数据存储", "播放偏好、名片等数据存储在本机。诊断日志仅记录功能状态、错误码、网络耗时等信息，在本机最多保留 7 天、500 条且不超过 512 KB；不记录密码、登录凭据、请求正文、聊天内容、名片或精确位置。你可以在问题反馈页面关闭记录、查看或清除日志。"),
			("4、第三方服务与网络请求", "使用在线资源或账号功能时，应用会访问相应的内容源或账号服务。诊断日志保存在本机，可以手动预览和导出。"),
			("5、你的权利", "你可以在应用内清理本地数据、清除应用数据或卸载应用以移除本机存储内容。"),
			("6、协议更新", "我们可能随版本更新调整本协议内容。更新后继续使用视为接受变更。")
		])
	}
}

struct CreditsView: View {
	private let entries = [
		("千凪Sennagi", "安卓开发 | WearOS开发 | Web开发 | PC开发 | UI/UX设计 | 内容维护"),
		("Sh1n3zZ", "网盘提供 | iOS开发"), ("水深火乐", "HarmonyOS开发"),
		("韩明哲IVORY", "UI/UX设计"), ("Mutsumi", "软件测试"),
		("一個小果冻", "美工"), ("白芷", "美工")
	]
	var body: some View {
		List {
			Section("制作人员") {
				ForEach(entries, id: \.0) { name, role in
					HStack(spacing: 10) {
						Image(systemName: "person.crop.circle.fill")
							.resizable().scaledToFit().foregroundStyle(.tertiary)
							.frame(width: 36, height: 36)
						VStack(alignment: .leading, spacing: 4) {
							Text(name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary).lineLimit(1).marquee()
							Text(role).font(.system(size: 13)).foregroundStyle(.secondary)
						}
					}
					.padding(.vertical, 6)
				}
			}
			Section {
				VStack(alignment: .leading, spacing: 4) {
					Text("特别感谢").font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
					Text(verbatim: "绫沫Yokina、王小辰、不透露、蜗牛Snail233、Pezib")
						.font(.system(size: 13)).foregroundStyle(.secondary)
				}.padding(.vertical, 6)
			}
		}
		.themedPageBackground().navigationTitle("制作人员").navigationBarTitleDisplayMode(.inline)
	}
}

struct OpenSourceLicensesView: View {
	private let libraries = [
		("Swift", "Apple · Apache-2.0"), ("SwiftUI", "Apple · Apple SDK"), ("SwiftData", "Apple · Apple SDK"),
		("SDWebImageSwiftUI", "SDWebImage · MIT"), ("AlertKit", "SparrowCode · MIT"), ("EFQRCode", "EyreFree · MIT")
	]
	var body: some View {
		List {
			Section { Text("本应用使用以下开源软件与资源，感谢所有作者与贡献者。").font(.system(size: 14)).foregroundStyle(.secondary) }
			Section {
				ForEach(libraries, id: \.0) { name, detail in
					VStack(alignment: .leading, spacing: 2) {
						Text(name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
						Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
					}
					.padding(.vertical, 6)
				}
			}
		}
		.themedPageBackground().navigationTitle("开放源代码许可").navigationBarTitleDisplayMode(.inline)
	}
}
