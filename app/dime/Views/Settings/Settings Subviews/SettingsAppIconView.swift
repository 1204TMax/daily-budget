//
//  SettingsAppIconView.swift
//  dime
//
//  Created by Rafael Soh on 5/11/23.
//

import Foundation
import SwiftUI

struct AppIconBundle: Hashable {
  let actualFileName: String
  let exampleFileName: String
  let displayName: String
  let displaySubtitle: String
}

struct SettingsAppIconView: View {
  @AppStorage("activeIcon", store: UserDefaults.standard)
  var activeIcon: String = "AppIcon"
  @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

  let options: [AppIconBundle] = [
    AppIconBundle(
      actualFileName: "AppIcon", exampleFileName: "BudgetAppIconPreview", displayName: "默认图标",
      displaySubtitle: "蓝色账本与预算符号"),
    AppIconBundle(
      actualFileName: "AppIcon1", exampleFileName: "AppIcon1_EG", displayName: "2.0 版",
      displaySubtitle: "由 @rudra_dsigns 设计，作品可在 X 上查看。"),
    AppIconBundle(
      actualFileName: "AppIcon2", exampleFileName: "AppIcon2_EG", displayName: "独角兽",
      displaySubtitle: "每日预算当然不会变成独角兽，不过留点想象也无妨。"),
    AppIconBundle(
      actualFileName: "AppIcon3", exampleFileName: "AppIcon3_EG", displayName: "1.5 版",
      displaySubtitle: "也是 @rudra_dsigns 设计的早期原型，我很喜欢。"),
    AppIconBundle(
      actualFileName: "AppIcon4", exampleFileName: "AppIcon4_EG", displayName: "经典版",
      displaySubtitle: "不到 30 分钟匆忙完成的每日预算最初版本图标。")
  ]

  @State private var position: Int?

  @Namespace var animation

  var body: some View {
    VStack(spacing: 10) {
      Text("应用图标")
        .font(.system(.title3, design: .rounded).weight(.semibold))
        .foregroundColor(Color.PrimaryText)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
          Button {
            self.presentationMode.wrappedValue.dismiss()
          } label: {
            SettingsBackButton()
          }
        }
        .padding(.bottom, 20)

      VStack(spacing: 0) {
        ForEach(options.indices, id: \.self) { index in
          HStack(spacing: 13) {
            Image(options[index].exampleFileName)
              .resizable()
              .aspectRatio(contentMode: .fill)
              .frame(width: 70, height: 70)
              .clipShape(RoundedRectangle(cornerRadius: 18))
              .shadow(color: .black.opacity(0.15), radius: 5, x: 5, y: 5)

            VStack(alignment: .leading, spacing: 3) {
              Text(options[index].displayName)
                .font(.system(.body, design: .rounded))
                .foregroundColor(Color.PrimaryText)

              Text(options[index].displaySubtitle)
                .font(.system(.caption, design: .rounded))
                .foregroundColor(Color.SubtitleText)
            }

            Spacer()

            if activeIcon == options[index].actualFileName {
              Image(systemName: "checkmark")
                .font(.system(.subheadline, design: .rounded))
                .foregroundColor(.DarkIcon.opacity(0.6))
                .matchedGeometryEffect(id: "tick", in: animation)
            } else {
              Image(systemName: "checkmark")
                .font(.system(.subheadline, design: .rounded))
                .foregroundColor(.SettingsBackground)
            }
          }
          .frame(maxWidth: .infinity)
          .contentShape(Rectangle())
          .onTapGesture {
            withAnimation {
              activeIcon = options[index].actualFileName
            }
          }
          .padding(.vertical, 15)
          .overlay(alignment: .bottom) {
            if index < (options.count - 1) {
              Divider()
            }
          }
        }
      }
      .padding(.horizontal, 15)
      .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))
      .onChange(of: activeIcon) { newValue in
        UIApplication.shared.setAlternateIconName(newValue == "AppIcon" ? nil : newValue)
      }
    }
    .modifier(SettingsSubviewModifier())
  }
}
