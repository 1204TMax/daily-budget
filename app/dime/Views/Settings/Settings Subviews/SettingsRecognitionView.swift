import Foundation
import SwiftUI

struct SettingsRecognitionView: View {
  @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>
  @State private var keyInput: String = ""
  @State private var storedStatus: String?
  @State private var feedback: String?

  var body: some View {
    VStack(spacing: 10) {
      Text("截图识别")
        .font(.system(.title3, design: .rounded).weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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
        Text("付款截图默认通过工作台识别。在这里保存自己的 DeepSeek API 密钥后，识别会改由本机直接请求 DeepSeek 完成，截图不再经过工作台。密钥只存放在本机钥匙串，仅用于本设备的截图识别。")
          .font(.system(.caption, design: .rounded).weight(.medium))
          .multilineTextAlignment(.leading)
          .foregroundColor(Color.SubtitleText)
          .padding(.horizontal, 15)
          .padding(.vertical, 12)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))

      VStack(spacing: 0) {
        HStack {
          Text("识别密钥")
            .font(.system(.body, design: .rounded))
            .foregroundColor(Color.PrimaryText)

          Spacer()

          Text(storedStatus ?? "未设置")
            .font(.system(.footnote, design: .rounded).weight(.medium))
            .foregroundColor(Color.SubtitleText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)

        SecureField("粘贴 DeepSeek API 密钥", text: $keyInput)
          .font(.system(.subheadline, design: .rounded))
          .textInputAutocapitalization(.never)
          .disableAutocorrection(true)
          .padding(.vertical, 9)

        Button {
          saveKey()
        } label: {
          Text("保存密钥")
            .font(.system(.body, design: .rounded).weight(.medium))
            .foregroundColor(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.SubtitleText : Color.PrimaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
        }
        .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        if storedStatus != nil {
          Button {
            deleteKey()
          } label: {
            Text("删除密钥")
              .font(.system(.body, design: .rounded).weight(.medium))
              .foregroundColor(.red)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 9)
          }
        }
      }
      .padding(.horizontal, 15)
      .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))

      if let feedback = feedback {
        Text(feedback)
          .font(.system(.caption, design: .rounded).weight(.medium))
          .multilineTextAlignment(.leading)
          .foregroundColor(Color.SubtitleText)
          .padding(.horizontal, 15)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      Text("可在 DeepSeek 开放平台创建 API 密钥；删除密钥后，截图识别会恢复走工作台。")
        .font(.system(.caption, design: .rounded).weight(.medium))
        .multilineTextAlignment(.leading)
        .foregroundColor(Color.SubtitleText)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)

      // Standalone installs never open the hub page that used to hold the only link
      // to the shortcut guide, so the key page offers it too.
      NavigationLink(destination: ReceiptCaptureSetupView()) {
        HStack {
          Text("快捷指令怎么搭：三步说明")
            .font(.system(.body, design: .rounded).weight(.medium))
            .foregroundColor(Color.PrimaryText)
          Spacer()
          Image(systemName: "chevron.right")
            .font(.system(.footnote, design: .rounded).weight(.semibold))
            .foregroundColor(Color.SubtitleText)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 9))
      }
    }
    .onAppear {
      refreshStatus()
    }
    .modifier(SettingsSubviewModifier())

  }

  private func refreshStatus() {
    do {
      storedStatus = try RecognitionKeyStore.shared.maskedDescription()
    } catch {
      storedStatus = "读取失败"
    }
  }

  private func saveKey() {
    do {
      try RecognitionKeyStore.shared.store(keyInput)
      keyInput = ""
      feedback = "识别密钥已保存，截图识别将改由本机直接请求 DeepSeek。"
    } catch {
      feedback = (error as? LocalizedError)?.errorDescription ?? "保存识别密钥失败，请重试。"
    }
    refreshStatus()
  }

  private func deleteKey() {
    do {
      try RecognitionKeyStore.shared.delete()
      feedback = "识别密钥已删除，截图识别恢复走工作台。"
    } catch {
      feedback = (error as? LocalizedError)?.errorDescription ?? "删除识别密钥失败，请重试。"
    }
    refreshStatus()
  }
}
