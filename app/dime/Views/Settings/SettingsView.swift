//
//  SettingsView.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import Combine
import CoreData
import ConfettiSwiftUI
import Foundation
import StoreKit
import SwiftUI
import UserNotifications
import WidgetKit

struct SettingsView: View {
  @Environment(\.dynamicTypeSize) var dynamicTypeSize

  @AppStorage("colourScheme", store: UserDefaults.standard)
  var colourScheme: Int = 0
  var colourSchemeString: String {
    if colourScheme == 1 {
      return "浅色"
    } else if colourScheme == 2 {
      return "深色"
    } else {
      return "跟随系统"
    }
  }

  @AppStorage("activeIcon", store: UserDefaults.standard)
  var activeIcon: String = "AppIcon"
  var appIconString: String {
    if activeIcon == "AppIcon1" {
      return "2.0 版"
    } else if activeIcon == "AppIcon2" {
      return "独角兽"
    } else if activeIcon == "AppIcon3" {
      return "1.5 版"
    } else if activeIcon == "AppIcon4" {
      return "经典版"
    } else {
      return "默认图标"
    }
  }

  @AppStorage("firstWeekday", store: UserDefaults.standard)
  var firstWeekday: Int = 1
  var firstWeekdayString: String {
    if firstWeekday == 1 {
      return "星期日"
    } else {
      return "星期一"
    }
  }

  @AppStorage("showNotifications", store: UserDefaults.standard)
  var showNotifications: Bool = false
  @AppStorage("notificationOption", store: UserDefaults.standard)
  var option: Int = 1
  var notificationString: String {
    if showNotifications {
      if option == 1 {
        return "早上"
      } else if option == 2 {
        return "晚上"
      } else {
        return "自定义时间"
      }
    } else {
      return "已关闭"
    }
  }

  @EnvironmentObject var appLockVM: AppLockViewModel
  @Namespace var animation

  @Environment(\.openURL) var openURL
  let supportEmail = SupportEmail(toAddress: "rafasohhh@gmail.com", subject: "问题反馈")
  let featureRequestEmail = SupportEmail(
    toAddress: "rafasohhh@gmail.com", subject: "功能建议")

  @AppStorage("numberEntryType", store: UserDefaults.standard)
  var numberEntryType: Int = 2

  var numberEntryString: String {
    if numberEntryType == 1 {
      return "自动补小数点"
    } else {
      return "整数金额"
    }
  }

  @AppStorage("showCents", store: UserDefaults.standard)
  var showCents: Bool = true

  @AppStorage("animated", store: UserDefaults.standard) var animated:
    Bool = true

  @AppStorage("currency", store: UserDefaults.standard) var currency:
    String = (Locale.current.currencyCode ?? "CNY")

  @AppStorage("incomeTracking", store: UserDefaults.standard)
  var incomeTracking: Bool = true
    
  @AppStorage("showExpenseOrIncomeSign", store: UserDefaults.standard)
  var showExpenseOrIncomeSign: Bool = true

  @AppStorage(
    "showUpcomingTransactions", store: UserDefaults.standard)
  var showUpcoming: Bool = true

  var upcomingString: String {
    if showUpcoming {
      return "显示"
    } else {
      return "隐藏"
    }
  }

    @AppStorage("haptics", store: UserDefaults.standard)
    var hapticType: Int = 1

    var hapticString: String {
      if hapticType == 0 {
        return "关闭"
      } else if hapticType == 1 {
        return "轻柔"
      } else {
        return "强烈"
      }
    }

  // popups

  @State var showTipJarMenu = false
  @State var showImportGuide = false
  @State var showUpdate: Bool = false
  @State private var exportError: String?

  @EnvironmentObject var tabBarManager: TabBarManager

  @EnvironmentObject var dataController: DataController

  var body: some View {
    NavigationView {
      VStack {
        HStack {
          Text("设置")
            .font(.system(.title, design: .rounded).weight(.semibold))

            //                        .font(.system(size: 25, weight: .semibold, design: .rounded))
            .accessibility(addTraits: .isHeader)
          Spacer()
        }
        .padding(.horizontal, 30)
        .padding(.top, 20)
        .padding(.bottom, 10)

        ScrollView(showsIndicators: false) {
          VStack(spacing: 5) {
            Text("常用")
              .font(.system(.footnote, design: .rounded).weight(.semibold))

              //                            .font(.system(size: 12, weight: .semibold, design: .rounded))
              .foregroundColor(Color.SubtitleText)
              .padding(.horizontal, 10)
              .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 13) {

              NavigationLink(destination: SettingsNotificationsView()) {
                SettingsRowView(
                  systemImage: "bell.fill", title: "提醒", colour: 102,
                  optionalText: notificationString)
              }

              SettingsRowView(
                systemImage: "coloncurrencysign.square.fill", title: "记账币种", colour: 103,
                optionalText: "人民币 CNY")

              NavigationLink(
                destination: SettingsNumberEntryView()
                  .onAppear {
                    withAnimation(.easeOut.speed(1.5)) {
                      tabBarManager.navigationHideTab()
                    }
                  }
                  .onDisappear {
                    withAnimation(.easeOut.speed(1.5)) {
                      tabBarManager.navigationShowTab()
                    }
                  }
              ) {
                SettingsRowView(
                  systemImage: "keyboard.fill", title: "数字输入方式", colour: 104,
                  optionalText: numberEntryString)
              }

              ToggleRow(
                icon: "faceid", color: "105", text: "应用锁",
                bool: appLockVM.isAppLockEnabled,
                onTap: {
                  appLockVM.appLockStateChange(appLockState: !appLockVM.isAppLockEnabled)
                })

              ToggleRow(
                icon: "banknote.fill", color: "106", text: "记录收入", bool: incomeTracking,
                onTap: {
                  incomeTracking.toggle()

                  if !incomeTracking {
                    UserDefaults.standard.set(
                      false, forKey: "insightsViewIncomeFiltering")
                    UserDefaults.standard.set(
                      3, forKey: "logInsightsType")
                  }
                })

              NavigationLink(destination: SettingsWeekStartView()) {
                SettingsRowView(systemImage: "calendar", title: "周期设置", colour: 109)
              }
                
            }
            .padding(10)
            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))
          }
          .padding(.horizontal, 20)
          .padding(.bottom, 25)
          .onChange(of: currency) { _ in
            WidgetCenter.shared.reloadAllTimelines()
          }
          .onChange(of: firstWeekday) { _ in
            WidgetCenter.shared.reloadAllTimelines()
          }
          .onChange(of: showCents) { _ in
            WidgetCenter.shared.reloadAllTimelines()
          }

          VStack(spacing: 5) {
            Text("外观")
              .font(.system(.footnote, design: .rounded).weight(.semibold))

              //                            .font(.system(size: 12, weight: .semibold, design: .rounded))
              .foregroundColor(Color.SubtitleText)
              .padding(.horizontal, 10)
              .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 13) {
              NavigationLink(destination: SettingsAppearanceView()) {
                SettingsRowView(
                  systemImage: "circle.righthalf.filled", title: "主题", colour: 100,
                  optionalText: colourSchemeString)
              }

              NavigationLink(destination: SettingsAppIconView()) {
                SettingsRowView(
                  systemImage: "app.badge.fill", title: "应用图标", colour: 101,
                  optionalText: appIconString)
              }

              ToggleRow(
                icon: "centsign.circle.fill", color: "107", text: "显示小数位", bool: showCents,
                onTap: {
                  showCents.toggle()
                })

              NavigationLink(destination: SettingsUpcomingView()) {
                SettingsRowView(
                  systemImage: "sun.min.fill", title: "未来账单", colour: 108,
                  optionalText: upcomingString)
              }
                
              ToggleRow(
                icon: "plusminus", color: "123", text: "显示收支符号", bool: showExpenseOrIncomeSign,
                onTap: {
                    showExpenseOrIncomeSign.toggle()
                })

              ToggleRow(
                icon: "hare.fill", color: "121", text: "图表动画", bool: animated, smaller: true,
                onTap: {
                  animated.toggle()
                })

            }
            .padding(10)
            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))
          }
          .padding(.horizontal, 20)
          .padding(.bottom, 25)
          .onChange(of: currency) { _ in
            WidgetCenter.shared.reloadAllTimelines()
          }
          .onChange(of: firstWeekday) { _ in
            WidgetCenter.shared.reloadAllTimelines()
          }
          .onChange(of: showCents) { _ in
            WidgetCenter.shared.reloadAllTimelines()
          }

          VStack(spacing: 5) {
            Text("数据")
              .font(.system(.footnote, design: .rounded).weight(.semibold))

              //                            .font(.system(size: 12, weight: .semibold, design: .rounded))
              .foregroundColor(Color.SubtitleText)
              .padding(.horizontal, 10)
              .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 13) {
              NavigationLink(
                destination: SettingsCategoryView()
                  .onAppear {
                    withAnimation(.easeOut.speed(1.5)) {
                      tabBarManager.navigationHideTab()
                    }
                  }
                  .onDisappear {
                    withAnimation(.easeOut.speed(1.5)) {
                      tabBarManager.navigationShowTab()
                    }
                  }

              ) {
                SettingsRowView(
                  systemImage: "rectangle.grid.2x2.fill", title: "分类管理", colour: 110)
              }

              NavigationLink(destination: QianjiHistoryView().navigationBarHidden(false)) {
                SettingsRowView(
                  systemImage: "clock.arrow.circlepath", title: "钱迹导入历史", colour: 130)
              }

              NavigationLink(destination: SettingsBackupView()) {
                SettingsRowView(
                  systemImage: "arrow.up.to.line.square", title: "数据备份", colour: 111,
                  optionalText: "工作台每日同步")
              }

              NavigationLink(destination: SettingsRecognitionView()) {
                SettingsRowView(
                  systemImage: "camera.viewfinder", title: "截图识别", colour: 115,
                  optionalText: "直连 DeepSeek")
              }

              SettingsRowView(
                systemImage: "externaldrive.fill", title: "账单存储", colour: 111,
                optionalText: "保存在本机")

              //
              //                            NavigationLink(destination: SettingsQuickAddWidgetView()) {
              //                                SettingsRowView(systemImage: "bolt.square.fill", title: "Quick-Add Widget", colour: 115)
              //                            }

              Button {
                showImportGuide = true
              } label: {
                SettingsRowView(
                  systemImage: "square.and.arrow.down.fill", title: "导入账单", colour: 112)
              }

              Button {
                exportData()
              } label: {
                SettingsRowView(
                  systemImage: "square.and.arrow.up.fill", title: "导出账单", colour: 113)
              }

              NavigationLink(destination: SettingsEraseView()) {
                SettingsRowView(systemImage: "xmark.bin.fill", title: "删除数据", colour: 114)
              }
            }
            .padding(10)
            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))
          }
          .padding(.horizontal, 20)
          .padding(.bottom, 25)

          VStack(spacing: 5) {
            Text("其他")
              .font(.system(.footnote, design: .rounded).weight(.semibold))

              //                            .font(.system(size: 12, weight: .semibold, design: .rounded))
              .foregroundColor(Color.SubtitleText)
              .padding(.horizontal, 10)
              .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 13) {

                NavigationLink(destination: SettingsHapticsView()) {
                  SettingsRowView(
                    systemImage: "hand.tap.fill", title: "触感反馈", colour: 100,
                    optionalText: hapticString)
                }

              NavigationLink(destination: SettingsGoofyView()) {
                SettingsRowView(systemImage: "flame.fill", title: "功能实验室", colour: 122)
              }

              Button {
                supportEmail.send(openURL: openURL)
              } label: {
                SettingsRowView(systemImage: "ladybug.fill", title: "反馈问题", colour: 124)
              }

              Button {
                featureRequestEmail.send(openURL: openURL)
              } label: {
                SettingsRowView(
                  systemImage: "hand.wave.fill", title: "功能建议", colour: 125)
              }

              Button {
                let url = "https://apps.apple.com/app/id1635280255?action=write-review"
                guard let writeReviewURL = URL(string: url)
                else { fatalError("Expected a valid URL") }
                UIApplication.shared.open(writeReviewURL, options: [:], completionHandler: nil)
              } label: {
                SettingsRowView(systemImage: "star.fill", title: "前往 App Store 评分", colour: 126)
              }

              Button {
                shareSheet(url: "https://apps.apple.com/app/id1635280255")
              } label: {
                SettingsRowView(systemImage: "shareplay", title: "推荐给朋友", colour: 127)
              }

              Button {
                if let url = URL(string: "https://www.x.com/budgetwithdime") {
                  UIApplication.shared.open(url)
                }
              } label: {
                SettingsRowView(systemImage: "bird.fill", title: "在 X 上关注 Dime", colour: 128)
                  .frame(maxWidth: .infinity)
              }

              Button {
                if let url = URL(string: "https://www.x.com/rarfell") {
                  UIApplication.shared.open(url)
                }
              } label: {
                SettingsRowView(
                  systemImage: "camera.fill", title: "在 X 上关注 Rafael", colour: 129)
              }
            }
            .padding(10)
            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))
          }
          .padding(.horizontal, 20)
          .padding(.bottom, 15)

          VStack(spacing: 5) {
            HStack(spacing: 3) {
              Text("版本 \(UIApplication.appVersion ?? "") (\(UIApplication.buildNumber ?? ""))")
                .font(.system(.footnote, design: .rounded).weight(.medium))

                //                                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundColor(Color.SubtitleText)

              Text("·")
                .font(.system(.footnote, design: .rounded).weight(.medium))

                .foregroundColor(Color.SubtitleText)

              Text("更新内容")
                .font(.system(.footnote, design: .rounded).weight(.medium))

                .foregroundColor(Color.PrimaryText)
                .onTapGesture {
                  showUpdate = true
                }
            }

            Text("由 \(makeAttributedString()) 用心打造 · 来自 🇸🇬")
              .font(.system(.footnote, design: .rounded).weight(.medium))

              .foregroundColor(Color.SubtitleText)
              .multilineTextAlignment(.center)
          }
          .padding(.horizontal, 25)
          .padding(.bottom, 95)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      }
      .navigationBarTitle("")
      .navigationBarHidden(true)
      .background(Color.PrimaryBackground)
      .fullScreenCover(isPresented: $showTipJarMenu) {
        TipJarAlert()
      }
      .fullScreenCover(isPresented: $showUpdate) {
        UpdateAlert()
      }
      .fullScreenCover(isPresented: $showImportGuide) {
        ImportDataView()
      }
      .alert("导出未完成", isPresented: Binding(
        get: { exportError != nil },
        set: { if !$0 { exportError = nil } }
      )) {
        Button("知道了", role: .cancel) { exportError = nil }
      } message: {
        Text(exportError ?? "请稍后重试。")
      }
    }
  }

  @ViewBuilder
    func ToggleRow(icon: String, color: String, text: String, bool: Bool, smaller: Bool = false, onTap: @escaping () -> Void)
    -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
            .font(.system(smaller ? .subheadline : .body, design: .rounded))
        .foregroundColor(.white)
        .frame(
          width: dynamicTypeSize > .xLarge ? 40 : 30, height: dynamicTypeSize > .xLarge ? 40 : 30,
          alignment: .center
        )
        .background(Color(color), in: RoundedRectangle(cornerRadius: 6))

      Text(text)
        .font(.system(.body, design: .rounded).weight(.medium))
        .lineLimit(1)
        .foregroundColor(Color.PrimaryText)

      Spacer()

      ZStack(alignment: bool ? .trailing : .leading) {
        Capsule()
          .frame(width: 42, height: 28)
          .foregroundColor(bool ? .green : .gray.opacity(0.8))

        Circle()
          .foregroundColor(Color.white)
          .padding(2)
          .frame(width: 28, height: 28)
          .matchedGeometryEffect(id: "toggle\(color)", in: animation)
      }
      .onTapGesture {
        withAnimation {
          onTap()
        }
      }
    }
    .frame(maxWidth: .infinity)
  }

  func makeAttributedString() -> AttributedString {
    var string = AttributedString("Rafael")
    string.foregroundColor = Color.PrimaryText
    string.link = URL(string: "https://www.x.com/rarfell")

    return string
  }

  func shareSheet(url: String) {
    let url = URL(string: url)
    let activityView = UIActivityViewController(activityItems: [url!], applicationActivities: nil)

    let allScenes = UIApplication.shared.connectedScenes
    let scene = allScenes.first { $0.activationState == .foregroundActive }

    if let windowScene = scene as? UIWindowScene {
      windowScene.keyWindow?.rootViewController?.present(
        activityView, animated: true, completion: nil)
    }
  }

  func exportData() {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS Z"

    do {
      let transactions = try dataController.container.viewContext.fetch(dataController.fetchRequestForExport())
      var rows = [["Date", "Note", "Amount", "Category", "Type"]]
      for transaction in transactions {
        guard let date = transaction.date, transaction.amount.isFinite else {
          exportError = "有账单缺少有效日期或金额，请检查后重新导出。"
          return
        }
        rows.append([
          formatter.string(from: date),
          transaction.wrappedNote,
          String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), transaction.wrappedAmount),
          transaction.category?.wrappedName ?? "",
          transaction.income ? "Income" : "Expense"
        ])
      }
      let csv = LedgerCSV.encode(rows: rows)
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("每日预算-账单导出.csv")
      try csv.write(to: url, atomically: true, encoding: .utf8)
      let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive }
      if let windowScene = scene as? UIWindowScene {
        windowScene.keyWindow?.rootViewController?.present(activity, animated: true)
      }
    } catch {
      exportError = "账单导出失败，请检查设备空间后重试。原账单仍保存在本机。"
    }
  }

}

struct TipJarAlert: View {
  @Environment(\.dismiss) var dismiss
  @Environment(\.colorScheme) var systemColorScheme
  @EnvironmentObject var unlockManager: UnlockManager

  @State private var offset: CGFloat = 0

  @AppStorage("bottomEdge", store: UserDefaults.standard)
  var bottomEdge: Double = 15

  @State var opacity = 0.0
  @State var counter = 0

  var bottomCaption: String {
    if unlockManager.failedTransaction {
      return "赞赏未能完成，请稍后重试。"
    } else if unlockManager.purchaseCount > 0 {
      return "Rafael 衷心感谢你的支持 \(Image(systemName: "heart.fill"))"
    } else {
      return "祝你今天愉快！"
    }
  }

  //    var sortedProducts: [SKProduct] {
  //        let holding = unlockManager.loadedProducts.sorted {
  //            $0.price.doubleValue > $1.price.doubleValue
  //        }
  //
  //        return holding
  //    }

  var body: some View {
    ZStack(alignment: .bottom) {
      Color.PrimaryBackground.opacity(opacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
          withAnimation(.easeIn(duration: 0.15)) {
            opacity = 0
            offset += 300
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            dismiss()
          }
        }
        .onAppear {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            withAnimation {
              opacity = 0.4
            }
          }
        }

      VStack {
        switch unlockManager.requestState {
        case .loading:
          ProgressView {
            Text("正在加载…")
              .font(.system(.body, design: .rounded).weight(.medium))
              //                            .font(.system(size: 18, weight: .medium, design: .rounded))
              .foregroundColor(Color.SubtitleText)
              .frame(maxWidth: .infinity)
              .frame(height: 200)
          }
        case .failed:
          Text("暂时无法加载赞赏选项，请稍后重试 🥲")
            .font(.system(.body, design: .rounded).weight(.medium))

            //                        .font(.system(size: 18, weight: .medium, design: .rounded))
            .multilineTextAlignment(.center)
            .foregroundColor(Color.SubtitleText)
            .frame(maxWidth: .infinity)
            .frame(height: 200)
        default:
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Image(systemName: "heart.fill")
                .font(.system(.callout, design: .rounded))

              //                                .font(.system(size: 16))
              Text("赞赏开发者")
                .font(.system(.title2, design: .rounded).weight(.medium))

              //                                .font(.system(size: 22, weight: .medium, design: .rounded))
            }
            .foregroundColor(.PrimaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
              Button {
                withAnimation(.easeIn(duration: 0.15)) {
                  opacity = 0
                  offset += 300
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                  dismiss()
                }
              } label: {
                Image(systemName: "xmark")
                  .font(.system(.subheadline, design: .rounded).weight(.semibold))

                  //                                    .font(.system(size: 14, weight: .semibold))
                  .foregroundColor(Color.SubtitleText)
                  .padding(7)
                  .background(Color.SecondaryBackground, in: Circle())
                  .contentShape(Circle())
              }
              .offset(x: 5, y: -5)
            }

            Text(
              "每日预算由一名学生开发者独立制作，永久免费，也没有付费墙或广告。如果你喜欢使用每日预算，也想支持后续开发，可以考虑小额赞赏。"
            )
            .font(.system(.callout, design: .rounded).weight(.medium))

            //                            .font(.system(size: 16, weight: .medium, design: .rounded))
            .foregroundColor(.SubtitleText)
            .padding(.bottom, 20)

            ProductView(
              products: unlockManager.loadedProducts.sorted {
                $0.price.doubleValue < $1.price.doubleValue
              }
            )
            .padding(.bottom, 20)

            Text(bottomCaption)
              .font(.system(.subheadline, design: .rounded).weight(.medium))

              //                                .font(.system(size: 14, weight: .medium, design: .rounded))
              .frame(maxWidth: .infinity)
              .foregroundColor(.SubtitleText)
          }
        }
      }
      .padding(18)
      .animation(.easeInOut, value: unlockManager.failedTransaction)
      .background(
        RoundedRectangle(cornerRadius: 13).fill(Color.PrimaryBackground).shadow(
          color: systemColorScheme == .dark ? Color.clear : Color.gray.opacity(0.25), radius: 6)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 13).stroke(
          systemColorScheme == .dark ? Color.gray.opacity(0.1) : Color.clear, lineWidth: 1.3)
      )
      .offset(y: offset)
      .confettiCannon(
        counter: $counter, num: 50, openingAngle: Angle(degrees: 0),
        closingAngle: Angle(degrees: 360), radius: 200
      )
      .gesture(
        DragGesture()
          .onChanged { gesture in
            if gesture.translation.height < 0 {
              offset = gesture.translation.height / 3
            } else {
              offset = gesture.translation.height
            }
          }
          .onEnded { value in
            if value.translation.height > 30 {
              withAnimation(.easeIn(duration: 0.15)) {
                opacity = 0
                offset += 300
              }
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                dismiss()
              }

            } else {
              withAnimation {
                offset = 0
              }
            }
          }
      )
      .padding(.horizontal, 17)
      .padding(.bottom, bottomEdge == 0 ? 13 : bottomEdge)
      .onChange(of: unlockManager.purchaseCount) { _ in
        counter += 1
      }
    }
    .edgesIgnoringSafeArea(.all)
    .background(BackgroundBlurView())
  }
}

struct ProductView: View {
  @EnvironmentObject var unlockManager: UnlockManager
  let products: [SKProduct]

  var body: some View {
    VStack {
      ForEach(products, id: \.self) { product in
        HStack {
          Text(getText(product.productIdentifier))

          Spacer()

          Button {
            unlock(product)
          } label: {
            Text(product.localizedPrice)
              .monospacedDigit()
              .padding(6)
              .background(
                Color.SecondaryBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous)
              )
          }
        }
      }
    }
    .foregroundColor(.PrimaryText)
    .font(.system(.body, design: .rounded).weight(.semibold))
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    //        .font(.system(size: 18, weight: .semibold, design: .rounded))
  }

  func unlock(_ product: SKProduct) {
    unlockManager.buy(product: product)
  }

  func getText(_ string: String) -> String {
    if string == "com.example.personalbudget.smalltip" {
      return "☕ 请开发者喝杯咖啡"
    } else if string == "com.example.personalbudget.mediumtip" {
      return "🌮 请开发者吃个塔可"
    } else if string == "com.example.personalbudget.largetip" {
      return "🍕 请开发者吃份披萨"
    } else {
      return ""
    }
  }
}

struct SettingsRowView: View {
  var systemImage: String
  var title: String
  var colour: Int
  var optionalText: String?

  @Environment(\.dynamicTypeSize) var dynamicTypeSize

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: systemImage)
        .font(.system(.body, design: .rounded))

        //                .font(.system(size: 17))
        //                .padding(5)
        .foregroundColor(.white)
        .frame(
          width: dynamicTypeSize > .xLarge ? 40 : 30, height: dynamicTypeSize > .xLarge ? 40 : 30,
          alignment: .center
        )
        .background(Color("\(colour)"), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

      Text(LocalizedStringKey(title))
        .font(.system(.body, design: .rounded).weight(.medium))

        //                .font(.system(size: 17, weight: .medium, design: .rounded))
        .lineLimit(1)
        .foregroundColor(Color.PrimaryText)

      Spacer()

      if optionalText != nil {
        Text(optionalText!)
          .font(.system(.body, design: .rounded))

          //                    .font(.system(size: 17, weight: .regular, design: .rounded))
          .foregroundColor(.DarkIcon.opacity(0.6))
          .layoutPriority(1)
          .padding(.trailing, -8)
      }

      Image(systemName: "chevron.forward")
        .font(.system(.subheadline, design: .rounded))
        //                .font(.system(size: 15))
        .foregroundColor(.DarkIcon.opacity(0.6))
    }
    .frame(maxWidth: .infinity)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }
}

struct SettingsCategoryView: View {
  @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

  var body: some View {
    CategoryView(mode: .settings, income: false)
      .navigationBarBackButtonHidden(true)
      .navigationBarTitle("")
      .navigationBarHidden(true)
      .background(Color.PrimaryBackground)
  }
}
