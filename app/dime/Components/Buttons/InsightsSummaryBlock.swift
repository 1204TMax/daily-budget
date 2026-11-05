//
//  InsightsSummaryBlock.swift
//  dime
//
//  Created by Rafael Soh on 19/11/23.
//

import Foundation
import SwiftUI

struct InsightsSummaryBlockView: View {
    let income: Bool
    let amountString: String
    let showOverlay: Bool
    var action: () -> Void

    var color: Color {
        income ? BudgetHomeStyle.depositAccent : BudgetHomeStyle.overdrawn
    }

    private var surfaceColors: [Color] {
        if income {
            return [BudgetHomeStyle.depositTop, BudgetHomeStyle.depositBottom]
        }
        return [
            Color(red: 1.00, green: 0.97, blue: 0.88),
            Color(red: 1.00, green: 0.92, blue: 0.72)
        ]
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: income ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 36, height: 36)
                    .background(color.opacity(0.13), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(income ? "Income" : "Expenses")
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(BudgetHomeStyle.mutedInk.opacity(0.82))

                    Text(amountString)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(BudgetHomeStyle.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(
                LinearGradient(colors: surfaceColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 17, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(showOverlay ? color.opacity(0.54) : .white.opacity(0.92), lineWidth: showOverlay ? 1.7 : 1.3)
            }
            .shadow(color: BudgetHomeStyle.softShadow.opacity(0.64), radius: 7, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
