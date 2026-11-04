//
//  UpdateSheet.swift
//  dime
//
//  Created by Rafael Soh on 13/9/23.
//

import Foundation
import SwiftUI

struct UpdateAlert: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var systemColorScheme

    @State private var offset: CGFloat = 0

    @AppStorage("bottomEdge", store: UserDefaults.standard) var bottomEdge: Double = 15

    @State var opacity = 0.0

    let welcomeFeatures = [
        WelcomeSheetFeatureRow(icon: "appclip", header: "Siri 快捷指令", subtitle: "新增 3 个 Siri 快捷指令，可快速添加账单或查看数据分析。"),
        WelcomeSheetFeatureRow(icon: "arrow.down.doc.fill", header: "导入账单", subtitle: "按照步骤说明，将其他应用中的历史账单导入。"),
        WelcomeSheetFeatureRow(icon: "sun.haze.fill", header: "未来账单", subtitle: "现在可以记录并查看未来日期的支出和收入。"),
        WelcomeSheetFeatureRow(icon: "app.gift.fill", header: "应用图标", subtitle: "新增 3 款拟物风格图标，由 @rudra_dsigns 精心设计。"),
        WelcomeSheetFeatureRow(icon: "circle.grid.2x2.fill", header: "页面重新设计", subtitle: "预算和分类创建页面已全面改版。"),
        WelcomeSheetFeatureRow(icon: "swatchpalette.fill", header: "自定义分类颜色", subtitle: "使用 iOS 自带的颜色选择器，为分类换上新颜色。"),
        WelcomeSheetFeatureRow(icon: "exclamationmark.octagon.fill", header: "提示样式更新", subtitle: "应用内的提示信息也都重新设计了。"),
        WelcomeSheetFeatureRow(icon: "calendar", header: "自定义周期", subtitle: "调整月度周期的起始日，让账单周期与发薪日对齐。")
    ]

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

            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Image(systemName: "star.fill")
                            .font(.system(.callout, design: .rounded))
//                            .font(.system(size: 16))
                        Text("本次更新")
                            .font(.system(.title2, design: .rounded).weight(.medium))
//                            .font(.system(size: 22, weight: .medium, design: .rounded))
                    }
                    .foregroundColor(.PrimaryText)

                    Text("版本 \(UIApplication.appVersion ?? "") (\(UIApplication.buildNumber ?? "")) · 2023年9月18日")
                        .font(.system(.subheadline, design: .rounded).weight(.medium))
//                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundColor(.SubtitleText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topTrailing) {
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
//                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color.SubtitleText)
                            .padding(7)
                            .background(Color.SecondaryBackground, in: Circle())
                            .contentShape(Circle())
                    }
                    .offset(x: 5, y: -5)
                }
                .padding(.bottom, 15)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(welcomeFeatures, id: \.self) { row in
                            HStack(alignment: .top, spacing: 15) {
                                Image(systemName: row.icon)
                                    .font(.system(.title2, design: .rounded))
//                                    .font(.system(size: 24, weight: .regular))
                                    .foregroundColor(Color.SubtitleText)
                                    .frame(width: 35, alignment: .leading)
                                    .offset(y: 2)

                                VStack(alignment: .leading, spacing: 3.5) {
                                    Text(LocalizedStringKey(row.header))
                                        .font(.system(.body, design: .rounded).weight(.medium))
//                                        .font(.system(size: 18, weight: .medium, design: .rounded))
                                        .foregroundColor(Color.PrimaryText)

                                    Text(LocalizedStringKey(row.subtitle))
                                        .font(.system(.subheadline, design: .rounded).weight(.medium))
//                                        .font(.system(size: 16, weight: .regular, design: .rounded))
//                                            .lineSpacing(0.6)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .foregroundColor(Color.SubtitleText)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .frame(height: 300)

                Text("特别感谢 \(makeAttributedString()) 的贡献")
                    .font(.system(.footnote, design: .rounded).weight(.medium))
                    .foregroundColor(Color.SubtitleText)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 13).fill(Color.PrimaryBackground).shadow(color: systemColorScheme == .dark ? Color.clear : Color.gray.opacity(0.25), radius: 6))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(systemColorScheme == .dark ? Color.gray.opacity(0.1) : Color.clear, lineWidth: 1.3))
            .offset(y: offset)
            .padding(.horizontal, 17)
            .padding(.bottom, bottomEdge == 0 ? 13 : bottomEdge)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .edgesIgnoringSafeArea(.all)
        .background(BackgroundBlurView())
    }

    func makeAttributedString() -> AttributedString {
        var string = AttributedString("Yumi")
        string.foregroundColor = Color.PrimaryText
        string.link = URL(string: "https://yumiizumi.com/")

        return string
    }
}
