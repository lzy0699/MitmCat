import Foundation

extension Notification.Name {
    static let appLanguageDidChange = Notification.Name("MitmCat.appLanguageDidChange")
}

enum AppLanguage: String, CaseIterable {
    case system
    case zhHans = "zh-Hans"
    case en

    var displayName: String {
        switch self {
        case .system: return L10n.t(.languageSystem)
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

/// Runtime-switchable UI language. Only English and Simplified Chinese are
/// supported; `.system` follows the device language (Chinese when the system
/// prefers a Chinese language, English otherwise).
final class LanguageManager {
    static let shared = LanguageManager()

    private let defaultsKey = "appLanguagePreference"

    private(set) var preference: AppLanguage

    private init() {
        let raw = UserDefaults.standard.string(forKey: defaultsKey)
        preference = raw.flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    var isChinese: Bool {
        switch preference {
        case .zhHans:
            return true
        case .en:
            return false
        case .system:
            if let first = Locale.preferredLanguages.first,
               first.lowercased().hasPrefix("zh") {
                return true
            }
            return Locale.current.identifier.lowercased().hasPrefix("zh")
        }
    }

    func setPreference(_ language: AppLanguage) {
        guard language != preference else { return }
        preference = language
        UserDefaults.standard.set(language.rawValue, forKey: defaultsKey)
        NotificationCenter.default.post(name: .appLanguageDidChange, object: nil)
    }
}

enum L10n {
    static func t(_ key: Key) -> String {
        let pair = table[key] ?? (key.rawValue, key.rawValue)
        return LanguageManager.shared.isChinese ? pair.1 : pair.0
    }

    static func f(_ key: Key, _ args: CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }

    enum Key: String {
        case settings, language, languageSystem, languageFooter, version, about
        case done, cancel, save, delete, rename, create, clear, copy, refresh, dismiss
        case exportHAR, logs, history, historyAndFavorites, searchPlaceholder
        case capture, connecting, disconnecting, reconnecting, stopped
        case captureActive, disconnected, readyToCapture, unknown
        case traffic, ofCount, interceptHint
        case noMatchingRequests, noMatchingMessage, listeningForTraffic, listeningMessage
        case noCapturesYet, noCapturesMessage, resetFilters
        case favorite, unfavorite, addToFavorites, removeFromFavorites
        case addedToFavorites, removedFromFavorites, addedToGroup
        case copyURL, copiedURL, copyCURL, copiedCURL
        case copyResponseBody, copiedResponseBody, copyRequestBody, copiedRequestBody
        case copyFullReport, copiedFullReport, shareCapture
        case copied, copiedItem, copiedBase64, copiedBody, copiedHeaders, copiedLogs
        case sessions, favorites, sessionsCount, favoritesCount, proxyLogs
        case clearAllSessions, clearAllFavorites
        case clearSessionsTitle, clearSessionsAction, clearFavoritesTitle, clearFavoritesAction
        case swipeSessionHint, swipeGroupHint
        case noSessionsYet, noSessionsMessage, noFavoritesYet, noFavoritesMessage
        case noGroupsYet, noGroupsMessage
        case newGroup, createGroup, groupNamePlaceholder, chooseGroup, defaultGroup
        case deleteGroupTitle, deleteGroupMessage, deleteGroupAction
        case renameSession, renameGroup, namePlaceholder, groupExistsMessage
        case requestsCount, requestCountSingular, errorsCount, active
        case deleteSession, deleteSessionTitle, deleteSessionAction
        case filterSessionPlaceholder, noRequests, noRequestsMessage, noMatchingSessionMessage
        case overview, request, response, duration
        case general, actions, method, status, scheme, host, path, timestamp
        case requestSize, responseSize, contentType
        case headers, requestHeaders, responseHeaders, body
        case pretty, raw, wrap, noWrap, noHeadersCaptured
        case bodyNotCaptured, emptyBody, binaryPayload
        case filterAll, filterErrors
        case noLogsYet, noLogsMessage
        case detailStatus, detailTime, detailDuration, detailRequestSize, detailResponseSize
        case detailError, detailRequestHeaders, detailRequestBody
        case detailResponseHeaders, detailResponseBody
        case groupItemsCount, exportFailed
        case diagnostics, tunnelEvents, noProxyLogEntries
        case export, exportJSON, exportCSV, exportZIP, chooseExportFormat
        case pauseCapture, resumeCapture, paused
        case clearCurrent, clearCurrentTitle, clearCurrentMessage, clearCurrentAction
        case deleteFiltered, deleteFilteredTitle, deleteFilteredMessage, deleteFilteredAction
        case editAndReplay, sendRequest, sending, replayResponse, replayFailed
        case urlLabel, headersEditHint, bodyEditHint, customMethod
        case saveFile, mediaPreview, playVideo, playAudio
        case truncatedBodyNote, bodyBytesUnavailable, partialBodyNote
        case base64Decoded, showOriginal, showDecoded
        case projectHome, openProjectHome
    }

    // (English, Simplified Chinese)
    private static let table: [Key: (String, String)] = [
        .settings: ("Settings", "设置"),
        .language: ("Language", "显示语言"),
        .languageSystem: ("Follow System", "跟随系统"),
        .languageFooter: ("The interface language changes immediately, without restarting the app.",
                          "切换后界面语言立即生效，无需重启应用。"),
        .version: ("Version", "版本"),
        .about: ("About", "关于"),
        .done: ("Done", "完成"),
        .cancel: ("Cancel", "取消"),
        .save: ("Save", "保存"),
        .delete: ("Delete", "删除"),
        .rename: ("Rename", "重命名"),
        .create: ("Create", "创建"),
        .clear: ("Clear", "清除"),
        .copy: ("Copy", "复制"),
        .refresh: ("Refresh", "刷新"),
        .dismiss: ("Dismiss", "关闭"),
        .exportHAR: ("Export HAR", "导出 HAR"),
        .logs: ("Logs", "日志"),
        .history: ("History", "历史记录"),
        .historyAndFavorites: ("History and Favorites", "历史记录与收藏夹"),
        .searchPlaceholder: ("Filter by host, path, method, or status", "按主机、路径、方法或状态筛选"),
        .capture: ("Capture", "抓包"),
        .connecting: ("Connecting…", "连接中…"),
        .disconnecting: ("Disconnecting…", "断开中…"),
        .reconnecting: ("Reconnecting…", "重新连接中…"),
        .stopped: ("Stopped", "已停止"),
        .captureActive: ("Capture Active", "抓包已开启"),
        .disconnected: ("Disconnected", "已断开"),
        .readyToCapture: ("Ready to Capture", "准备抓包"),
        .unknown: ("Unknown", "未知"),
        .traffic: ("TRAFFIC", "流量"),
        .ofCount: ("%d of %d", "%d / %d"),
        .interceptHint: ("Intercepts HTTP/HTTPS traffic from apps using the system proxy.",
                         "拦截使用系统代理的应用的 HTTP/HTTPS 流量。"),
        .noMatchingRequests: ("No Matching Requests", "没有匹配的请求"),
        .noMatchingMessage: ("Try a different search query or clear your filters.",
                             "换个搜索词，或清除当前筛选。"),
        .listeningForTraffic: ("Listening for Traffic", "正在监听流量"),
        .listeningMessage: ("Open Safari or another app to inspect HTTP and HTTPS requests.",
                            "打开 Safari 或其他应用，即可查看 HTTP 与 HTTPS 请求。"),
        .noCapturesYet: ("No Captures Yet", "暂无抓包记录"),
        .noCapturesMessage: ("Enable Capture above to start inspecting requests.",
                             "开启上方抓包开关即可开始查看请求。"),
        .resetFilters: ("Reset Filters", "重置筛选"),
        .favorite: ("Favorite", "收藏"),
        .unfavorite: ("Unfavorite", "取消收藏"),
        .addToFavorites: ("Add to Favorites", "添加到收藏夹"),
        .removeFromFavorites: ("Remove from Favorites", "从收藏夹移除"),
        .addedToFavorites: ("Added to Favorites", "已添加到收藏夹"),
        .removedFromFavorites: ("Removed from Favorites", "已从收藏夹移除"),
        .addedToGroup: ("Added to \"%@\"", "已收藏到「%@」"),
        .copyURL: ("Copy URL", "复制 URL"),
        .copiedURL: ("Copied URL", "已复制 URL"),
        .copyCURL: ("Copy as cURL", "复制为 cURL"),
        .copiedCURL: ("Copied cURL", "已复制 cURL"),
        .copyResponseBody: ("Copy Response Body", "复制响应体"),
        .copiedResponseBody: ("Copied Response Body", "已复制响应体"),
        .copyRequestBody: ("Copy Request Body", "复制请求体"),
        .copiedRequestBody: ("Copied Request Body", "已复制请求体"),
        .copyFullReport: ("Copy Full Report", "复制完整报告"),
        .copiedFullReport: ("Copied Full Report", "已复制完整报告"),
        .shareCapture: ("Share Capture", "分享记录"),
        .copied: ("Copied", "已复制"),
        .copiedItem: ("Copied %@", "已复制 %@"),
        .copiedBase64: ("Copied Base64", "已复制 Base64"),
        .copiedBody: ("Copied Body", "已复制内容"),
        .copiedHeaders: ("Copied Headers", "已复制头信息"),
        .copiedLogs: ("Copied Logs", "已复制日志"),
        .sessions: ("Sessions", "抓包记录"),
        .favorites: ("Favorites", "收藏夹"),
        .sessionsCount: ("Sessions (%d)", "抓包记录 (%d)"),
        .favoritesCount: ("Favorites (%d)", "收藏夹 (%d)"),
        .proxyLogs: ("Proxy Logs", "代理日志"),
        .clearAllSessions: ("Clear All Sessions", "清除所有抓包记录"),
        .clearAllFavorites: ("Clear All Favorites", "清除所有收藏"),
        .clearSessionsTitle: ("Clear all capture sessions?", "清除所有抓包记录？"),
        .clearSessionsAction: ("Clear %d Sessions", "清除 %d 条记录"),
        .clearFavoritesTitle: ("Clear all favorite requests?", "清除所有收藏的请求？"),
        .clearFavoritesAction: ("Clear %d Favorites", "清除 %d 条收藏"),
        .swipeSessionHint: ("Swipe left on a session to rename, export (HAR/JSON/CSV/ZIP), or delete it.",
                            "左滑记录可重命名、导出（HAR/JSON/CSV/ZIP）或删除。"),
        .swipeGroupHint: ("Swipe left on a group to rename, export (HAR/JSON/CSV/ZIP), or delete it.",
                          "左滑分组可重命名、导出（HAR/JSON/CSV/ZIP）或删除。"),
        .noSessionsYet: ("No Sessions Yet", "暂无抓包记录"),
        .noSessionsMessage: ("Each capture session is automatically saved with its exact date and time.",
                             "每次抓包都会按日期时间自动保存为一条记录。"),
        .noFavoritesYet: ("No Favorites Yet", "暂无收藏"),
        .noFavoritesMessage: ("Star any request from the list or detail screen to save it into a group here.",
                              "在列表或详情页点星标，即可把请求收藏到这里的分组中。"),
        .noGroupsYet: ("No Groups Yet", "暂无分组"),
        .noGroupsMessage: ("Create a group, or star a request and choose a group to save it into.",
                           "新建一个分组，或收藏请求时选择要存放的分组。"),
        .newGroup: ("New Group…", "新建分组…"),
        .createGroup: ("Create Group", "新建分组"),
        .groupNamePlaceholder: ("Group name", "分组名称"),
        .chooseGroup: ("Choose a group for this request", "选择收藏到的分组"),
        .defaultGroup: ("Default", "默认分组"),
        .deleteGroupTitle: ("Delete group \"%@\"?", "删除分组「%@」？"),
        .deleteGroupMessage: ("Its %d favorite requests will also be deleted. This cannot be undone.",
                              "组内 %d 条收藏请求会一并删除，此操作不可恢复。"),
        .deleteGroupAction: ("Delete Group", "删除分组"),
        .renameSession: ("Rename Session", "重命名记录"),
        .renameGroup: ("Rename Group", "重命名分组"),
        .namePlaceholder: ("Name", "名称"),
        .groupExistsMessage: ("A group with this name already exists.", "已存在同名分组。"),
        .requestsCount: ("%d requests", "%d 条请求"),
        .requestCountSingular: ("%d request", "%d 条请求"),
        .errorsCount: ("%d err", "%d 错误"),
        .active: ("Active", "进行中"),
        .deleteSession: ("Delete session", "删除记录"),
        .deleteSessionTitle: ("Delete this capture session?", "删除这条抓包记录？"),
        .deleteSessionAction: ("Delete Session", "删除记录"),
        .filterSessionPlaceholder: ("Filter session requests", "筛选本组请求"),
        .noRequests: ("No Requests", "暂无请求"),
        .noRequestsMessage: ("No requests recorded in this session.", "这条记录中没有请求。"),
        .noMatchingSessionMessage: ("Try a different search query or filter.", "换个搜索词或筛选条件。"),
        .overview: ("Overview", "概览"),
        .request: ("Request", "请求"),
        .response: ("Response", "响应"),
        .duration: ("Duration", "耗时"),
        .general: ("GENERAL", "基本信息"),
        .actions: ("ACTIONS", "操作"),
        .method: ("Method", "方法"),
        .status: ("Status", "状态"),
        .scheme: ("Scheme", "协议"),
        .host: ("Host", "主机"),
        .path: ("Path", "路径"),
        .timestamp: ("Timestamp", "时间"),
        .requestSize: ("Request Size", "请求大小"),
        .responseSize: ("Response Size", "响应大小"),
        .contentType: ("Content-Type", "Content-Type"),
        .headers: ("HEADERS", "头信息"),
        .requestHeaders: ("REQUEST HEADERS", "请求头"),
        .responseHeaders: ("RESPONSE HEADERS", "响应头"),
        .body: ("BODY", "内容"),
        .pretty: ("Pretty", "格式化"),
        .raw: ("Raw", "原始"),
        .wrap: ("Wrap", "换行"),
        .noWrap: ("No Wrap", "不换行"),
        .noHeadersCaptured: ("No headers captured", "未捕获到头信息"),
        .bodyNotCaptured: ("Body not captured", "未捕获到内容"),
        .emptyBody: ("Empty body", "内容为空"),
        .binaryPayload: ("Binary payload (Base64 preview) · Tap to copy",
                         "二进制内容（Base64 预览）· 点按复制"),
        .filterAll: ("All", "全部"),
        .filterErrors: ("Errors", "错误"),
        .noLogsYet: ("No Logs Yet", "暂无日志"),
        .noLogsMessage: ("Tunnel diagnostics and proxy logs will appear here.",
                         "隧道诊断与代理日志会显示在这里。"),
        .detailStatus: ("Status", "状态"),
        .detailTime: ("Time", "时间"),
        .detailDuration: ("Duration", "耗时"),
        .detailRequestSize: ("Request size", "请求大小"),
        .detailResponseSize: ("Response size", "响应大小"),
        .detailError: ("Error", "错误"),
        .detailRequestHeaders: ("Request headers", "请求头"),
        .detailRequestBody: ("Request body", "请求体"),
        .detailResponseHeaders: ("Response headers", "响应头"),
        .detailResponseBody: ("Response body", "响应体"),
        .groupItemsCount: ("%d items", "%d 条"),
        .exportFailed: ("Export failed", "导出失败"),
        .diagnostics: ("Diagnostics", "诊断信息"),
        .tunnelEvents: ("Tunnel Events", "隧道事件"),
        .noProxyLogEntries: ("(No proxy log entries yet)", "（暂无代理日志）"),
        .export: ("Export", "导出"),
        .exportJSON: ("Export JSON", "导出 JSON"),
        .exportCSV: ("Export CSV", "导出 CSV"),
        .exportZIP: ("Export ZIP", "导出 ZIP"),
        .chooseExportFormat: ("Choose an export format", "选择导出格式"),
        .pauseCapture: ("Pause", "暂停"),
        .resumeCapture: ("Resume", "继续"),
        .paused: ("Paused", "已暂停"),
        .clearCurrent: ("Clear", "清除"),
        .clearCurrentTitle: ("Clear current captures?", "清除当前抓包记录？"),
        .clearCurrentMessage: ("The %d records on this page will be removed. History and favorites are not affected.",
                               "当前页面的 %d 条记录将被移除，历史记录与收藏夹不受影响。"),
        .clearCurrentAction: ("Clear %d Records", "清除 %d 条记录"),
        .deleteFiltered: ("Delete Filtered", "删除筛选结果"),
        .deleteFilteredTitle: ("Delete filtered results?", "删除筛选结果？"),
        .deleteFilteredMessage: ("The %d records matching the current filter will be deleted from this page.",
                                 "当前筛选命中的 %d 条记录将从本页面删除。"),
        .deleteFilteredAction: ("Delete %d Records", "删除 %d 条记录"),
        .editAndReplay: ("Edit & Replay", "编辑并重放"),
        .sendRequest: ("Send", "发送"),
        .sending: ("Sending…", "发送中…"),
        .replayResponse: ("Response", "响应结果"),
        .replayFailed: ("Request failed", "请求失败"),
        .urlLabel: ("URL", "URL"),
        .headersEditHint: ("One header per line: Key: Value", "每行一个请求头：Key: Value"),
        .bodyEditHint: ("Request body (optional)", "请求体（可选）"),
        .customMethod: ("Custom method", "自定义方法"),
        .saveFile: ("Save File", "保存文件"),
        .mediaPreview: ("MEDIA PREVIEW", "媒体预览"),
        .playVideo: ("Play Video", "播放视频"),
        .playAudio: ("Play Audio", "播放音频"),
        .truncatedBodyNote: ("Only the first 4 MB is kept; the saved file is truncated.",
                             "仅保留前 4 MB，保存的文件不完整。"),
        .bodyBytesUnavailable: ("Raw bytes were not stored for this record.",
                                "这条记录未保存原始字节。"),
        .partialBodyNote: ("Only the captured preview bytes are available.",
                           "仅有抓包预览部分的字节可用。"),
        .base64Decoded: ("Base64 decoded", "Base64 已解码"),
        .showOriginal: ("Original", "原文"),
        .showDecoded: ("Decoded", "解码"),
        .projectHome: ("Project Home", "项目主页"),
        .openProjectHome: ("github.com/lzy0699/MitmCat", "github.com/lzy0699/MitmCat"),
    ]
}
