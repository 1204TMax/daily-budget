//
//  CustomTabBar.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import CoreData
import Foundation
import SwiftUI

struct CustomTabBar: View {
    @EnvironmentObject var appLockVM: AppLockViewModel
    @Binding var currentTab: String
    var topEdge: CGFloat
    var bottomEdge: CGFloat
    @State var addTransaction: Bool = false
    @State private var didOpenOnLaunch = false
    @State private var wasInBackground = false
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var hubClient: HubIncomeClient

    @State var checkingFace: Bool = false

    @FetchRequest(sortDescriptors: []) private var transactions: FetchedResults<Transaction>

    @State var count = 0
    @Binding var counter: Int

    var launchAdd: Bool

    @AppStorage("confetti", store: UserDefaults.standard) var confetti: Bool = false
    @AppStorage("firstTransactionViewLaunch", store: UserDefaults.standard) var firstLaunch: Bool = true

    @State var animate = false

    private var isZoomed: Bool {
        UIScreen.main.scale != UIScreen.main.nativeScale
    }

    var body: some View {
        HStack(spacing: 4) {
            TabButton(
                image: "Today",
                symbol: "house",
                title: "今日",
                zoomed: isZoomed,
                currentTab: $currentTab,
                selectedSymbol: "house.fill",
                selectedTint: BudgetHomeStyle.primaryActionGreen
            )

            TabButton(image: "Log", symbol: "doc.text", title: "账单", zoomed: isZoomed, currentTab: $currentTab, selectedSymbol: "doc.text.fill")

            VStack(spacing: 5) {
                Button {
                    let impactMed = UIImpactFeedbackGenerator(style: .light)
                    impactMed.impactOccurred()
                    addTransaction = true
                } label: {
                    Image(systemName: "plus")
                        .contentShape(Circle())
                }
                .buttonStyle(MyButtonStyle())
                .accessibilityLabel("记账")

                Text("记账")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color(red: 0.44, green: 0.45, blue: 0.48))
            }
            .frame(width: 80, height: 54, alignment: .bottom)
            .background {
                ZStack {
                    Circle()
                        .fill(BudgetHomeStyle.primaryActionGreen.opacity(0.12))
                        .frame(width: 92, height: 92)
                        .opacity(self.animate ? 0 : 1)
                        .scaleEffect(self.animate ? 1 : 0.4)
                    Circle()
                        .fill(BudgetHomeStyle.primaryActionGreen.opacity(0.18))
                        .frame(width: 76, height: 76)
                        .opacity(self.animate ? 0 : 1)
                        .scaleEffect(self.animate ? 1 : 0.6)
                }
                .position(x: 40, y: 3)
                .allowsHitTesting(false)
            }
            .onAppear {
                if transactions.isEmpty {
                    withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: false)) {
                        self.animate.toggle()
                    }
                }
            }
            .accessibilityLabel("Add New Transaction")

            TabButton(image: "Budget", symbol: "square.3.layers.3d", title: "预算", zoomed: isZoomed, currentTab: $currentTab)

            TabButton(image: "Settings", symbol: "gearshape", title: "设置", zoomed: isZoomed, currentTab: $currentTab, selectedSymbol: "gearshape.fill")
        }
        .padding(.horizontal, 15)
        .padding(.top, 14)
        .padding(.bottom, bottomEdge - 10)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.99, green: 0.985, blue: 1), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onAppear {
            guard !didOpenOnLaunch else { return }
            didOpenOnLaunch = true
            if !appLockVM.isAppLockEnabled || appLockVM.isAppUnLocked {
                DispatchQueue.main.async { addTransaction = true }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background { wasInBackground = true }
            if phase == .active, wasInBackground {
                wasInBackground = false
                if !appLockVM.isAppLockEnabled || appLockVM.isAppUnLocked { addTransaction = true }
            }
        }
        .onChange(of: appLockVM.isAppUnLocked) { unlocked in
            if unlocked { addTransaction = true }
        }
        .fullScreenCover(isPresented: $addTransaction, onDismiss: {
            if confetti {
                if count != transactions.count {
                    counter += 1
                }
            }

            if firstLaunch {
                firstLaunch = false
            }

        }, content: {
            QuickEntryView(onRequestSync: { Task { await hubClient.refreshCategories() } })
        })
        .onChange(of: launchAdd) { _ in
            addTransaction = true
        }
        .onChange(of: addTransaction) { _ in
            if addTransaction {
                count = transactions.count
            }
        }
        .onChange(of: transactions.count) { _ in
            if !transactions.isEmpty {
                self.animate = false
            } else {
                self.animate = true
            }
        }
        .onOpenURL { url in
            guard
                url.host == "newExpense"

            else {
                return
            }

            addTransaction = true
        }
    }
}

struct MyButtonStyle: ButtonStyle {
    func makeBody(configuration: Self.Configuration) -> some View {
        configuration.label
            .font(.system(size: 28, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 58, height: 58)
            .background(
                configuration.isPressed
                    ? BudgetHomeStyle.primaryActionGreen.opacity(0.82)
                    : BudgetHomeStyle.primaryActionGreen,
                in: Circle()
            )
            .shadow(color: BudgetHomeStyle.primaryActionGreen.opacity(0.3), radius: 6, x: 0, y: 3)
    }
}

struct BouncyButton: ButtonStyle {
    var duration: Double
    var scale: Double

    public func makeBody(configuration: Self.Configuration) -> some View {
        return configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
//            .scaleEffect(configuration.isPressed ? 1.3 : 1)
            .animation(.easeOut(duration: duration), value: configuration.isPressed)
    }
}

struct TabButton: View {
    var image: String
    var symbol: String? = nil
    var title: String? = nil
    var zoomed: Bool
    @Binding var currentTab: String
    var selectedSymbol: String? = nil
    var selectedTint: Color? = nil

    var body: some View {
        Button {
            DispatchQueue.main.async {
                currentTab = image
            }
        } label: {
            let isSelected = currentTab == image
            let displaySymbol = isSelected ? (selectedSymbol ?? symbol) : symbol
            VStack(spacing: 5) {
                if let displaySymbol {
                    Image(systemName: displaySymbol)
                        .font(.system(size: 26, weight: isSelected ? .semibold : .medium))
                        .frame(width: 32, height: 32)
                } else {
                    Image(image)
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 32, height: 32)
                }
                Text(title ?? image)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
            }
            .animation(.easeInOut(duration: 0.3), value: currentTab)
            .frame(maxWidth: .infinity)
            .foregroundColor(
                isSelected
                    ? selectedTint ?? Color.DarkIcon
                    : Color(red: 0.44, green: 0.45, blue: 0.48)
            )
        }
        .buttonStyle(BouncyButton(duration: 0.3, scale: 0.6))
        .accessibilityLabel(title ?? "\(image) tab")
        .accessibilityAddTraits(
            currentTab == image
                ? [.isButton, .isSelected]
                : .isButton
        )
    }
}
