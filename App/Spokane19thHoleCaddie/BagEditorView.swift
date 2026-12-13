import SpokaneGolfCore
import SwiftUI

/// Club list with carry yards, shared by onboarding step 4 and My Bag. Edits go straight to the profile.
struct BagEditorView: View {
    @Environment(GolferSession.self) private var session
    var idPrefix = "bag"
    var showsLoggedAverages = false
    @State private var showsAddList = false

    var body: some View {
        let bag = session.profile.bag
        VStack(alignment: .leading, spacing: 8) {
            ForEach(bag) { entry in
                row(entry)
                if entry.id != bag.last?.id { Divider() }
            }
            Button {
                showsAddList.toggle()
            } label: {
                Text(showsAddList ? "Hide club list" : "Add a club")
            }
            .buttonStyle(.yardage(.secondary))
            .accessibilityIdentifier("\(idPrefix).addClub")
            if showsAddList {
                let missing = Club.allCases.filter { club in !bag.contains { $0.club == club } }
                if missing.isEmpty {
                    Text("Every club is already in your bag.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                ForEach(missing) { club in
                    Button {
                        session.updateProfile { $0.toggleClub(club) }
                    } label: {
                        HStack {
                            Text(club.displayName)
                            Spacer(minLength: 0)
                            Image(systemName: "plus")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.yardage(.quiet))
                    .accessibilityIdentifier("\(idPrefix).add.\(club.rawValue)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).editor")
    }

    private func row(_ entry: ClubEntry) -> some View {
        let stat = showsLoggedAverages && !session.competitionMode ? session.tendencies.stat(for: entry.club) : nil
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.club.displayName)
                    .font(YardageBook.text(.body, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                if let stat, let average = stat.averageYards {
                    Text("Logged avg \(average) yd · \(stat.shotCount) \(stat.shotCount == 1 ? "shot" : "shots")")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
            }
            Spacer(minLength: 0)
            if let carry = entry.carryYards {
                IconButton(systemName: "minus", label: "Shorter \(entry.club.displayName)", enabled: carry > ClubEntry.carryRange.lowerBound, identifier: "\(idPrefix).less.\(entry.club.rawValue)") {
                    session.updateProfile { $0.setCarry(carry - 5, for: entry.club) }
                }
                Text("\(carry) yd")
                    .font(YardageBook.text(.body, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(YardageBook.ink)
                    .frame(minWidth: 62)
                    .accessibilityLabel("\(entry.club.displayName) carries \(carry) yards")
                IconButton(systemName: "plus", label: "Longer \(entry.club.displayName)", enabled: carry < ClubEntry.carryRange.upperBound, identifier: "\(idPrefix).more.\(entry.club.rawValue)") {
                    session.updateProfile { $0.setCarry(carry + 5, for: entry.club) }
                }
            } else {
                Text("No carry")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            IconButton(systemName: "xmark", label: "Remove \(entry.club.displayName)", identifier: "\(idPrefix).remove.\(entry.club.rawValue)") {
                session.updateProfile { $0.toggleClub(entry.club) }
            }
        }
    }
}
