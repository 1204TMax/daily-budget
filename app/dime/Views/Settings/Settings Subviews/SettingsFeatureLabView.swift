//
//  SettingsFeatureLabView.swift
//  dime
//
//  Created by Rafael Soh on 5/11/23.
//

import Foundation
import SwiftUI

struct SettingsGoofyView: View {
  @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

  @AppStorage("confetti", store: UserDefaults.standard) var confetti:
    Bool = false

  //    @AppStorage("chromatic", store: UserDefaults.standard) var chromatic: Bool = false

  @AppStorage("logViewLineGraph", store: UserDefaults.standard)
  var lineGraph: Bool = false

  @AppStorage("budgetViewStyle", store: UserDefaults.standard)
  var budgetRows: Bool = false

  @AppStorage("swapTimeLabel", store: UserDefaults.standard)
  var swapTimeLabel: Bool = false

  @AppStorage(
    "showTransactionRecommendations", store: UserDefaults.standard)
  var showRecommendations: Bool = false

  @Namespace var animation

  var body: some View {
    VStack(spacing: 10) {
      Text("功能实验室")
        .font(.system(.title3, design: .rounded).weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        //                .font(.system(size: 20, weight: .semibold, design: .rounded))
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

      ScrollView {
        VStack(spacing: 0) {
          ToggleRow(text: "支出时显示彩纸", bool: $confetti, id: 1)

          ToggleRow(text: "显示折线图", bool: $lineGraph, id: 2)

          ToggleRow(text: "预算列表样式", bool: $budgetRows, id: 3)
        }
        .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))

        Text("实验功能，使用时请谨慎。")
          .font(.system(.caption, design: .rounded).weight(.medium))
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          //                    .font(.system(size: 12, weight: .medium, design: .rounded))
          .foregroundColor(Color.SubtitleText)
          .padding(.horizontal, 15)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.bottom, 30)

        ToggleRow(text: "用分类替换时间", bool: $swapTimeLabel, id: 4)
          .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))

        Text(
          "将每笔账单的时间替换为所属分类。若未填写备注，备注会默认使用分类名称，因此两处内容可能重复。"
        )
        .font(.system(.caption, design: .rounded).weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        //                    .font(.system(size: 12, weight: .medium, design: .rounded))
        .foregroundColor(Color.SubtitleText)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 30)

        ToggleRow(text: "显示备注建议", bool: $showRecommendations, id: 5)
          .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))

        Text(
          "在新增账单页的备注栏输入时，显示账单建议。"
        )
        .font(.system(.caption, design: .rounded).weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        //                    .font(.system(size: 12, weight: .medium, design: .rounded))
        .foregroundColor(Color.SubtitleText)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 30)
      }

      //            ToggleRow(text: "Miles-Morales Effect", bool: $chromatic, id: 5)
      //            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))
      //
      //            Text("Enables a chromatic abberation effect on the 'New Transaction' page when a future date is set.")
      //                .font(.system(size: 12, weight: .medium, design: .rounded))
      //                .foregroundColor(Color.SubtitleText)
      //                .padding(.horizontal, 15)
      //                .frame(maxWidth: .infinity, alignment: .leading)
      //                .padding(.bottom, 30)
    }
    .modifier(SettingsSubviewModifier())
  }

  @ViewBuilder
  func ToggleRow(text: String, bool: Binding<Bool>, id: Int) -> some View {
    HStack {
      Text(text)
        .font(.system(.body, design: .rounded))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        //                .font(.system(size: 17, weight: .regular, design: .rounded))
        .foregroundColor(Color.PrimaryText)

      Spacer()

      ZStack(alignment: bool.wrappedValue ? .trailing : .leading) {
        Capsule()
          .frame(width: 42, height: 28)
          .foregroundColor(bool.wrappedValue ? .green : .gray.opacity(0.8))

        Circle()
          .foregroundColor(Color.white)
          .padding(2)
          .frame(width: 28, height: 28)
          .matchedGeometryEffect(id: "toggle\(id)", in: animation)
      }
      .onTapGesture {
        withAnimation {
          bool.wrappedValue.toggle()
        }
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 9)
    .padding(.horizontal, 15)
  }
}
