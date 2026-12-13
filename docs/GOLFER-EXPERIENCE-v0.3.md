# Golfer-experience upgrades, v0.3

Source: public golfer reviews of the four City of Spokane courses, checked 2026-12-13, and the City's online tee time page (https://my.spokanecity.org/golf/online-tee-time/, retrieved 2026-12-13). Review quotes are not reproduced. Terrain wording in the app is "Golfers describe...", never presented as a City fact.

## Evidence to feature

| What golfers reported | Feature | Where |
| --- | --- | --- |
| The Creek at Qualchan (Aug 2025, Oct 2026): a cart age restriction first learned at check-in, after buying the round | Cart rule shown first in "Before you go" and inline the moment "I want a cart" is switched on; saving needs an acknowledgement | `CoursePolicyPack`, `CartBookingNotice`, `TeeTimeReservation.validate` |
| Downriver (Aug 2026): disagreement over a paid walk-on time; (Sep 2026): reservations believed lost | "My tee time" confirmation card with code, party, payment status and a change history | `TeeTimeReservation`, `TeeTimeConfirmationCard` |
| Surprise rules at check-in in general | Cancellation deadline, no-show rule, discounts-at-check-in and suggested arrival, all before play | `BookingRules`, `CheckInGuidance` |
| Slow rounds (about 5 h 25 min reported at Qualchan) and no word on delays | Pace card with a golfer-entered delay notice | `PaceTracker`, `PaceNotice` |
| Confusing on-course directions (Qualchan) | First-visit tip to check each hole card, and a next-hole card using existing map data | `FirstVisitGuide`, `NextHoleGuidance` |
| Indian Canyon hilly, Esmeralda walkable, Downriver busy with starter coordination | Short golfer-reported terrain lines per course | `TerrainGuide` |
| No measurement of failed booking attempts | "I couldn't get a time" log and split feedback with an "acceptable time" question | `BookingAttempt`, `RoundFeedback`, `FeedbackSummary` |

## What is a City fact and what is not

City page facts used as written: online tee times open 7 days ahead at 2 p.m.; at most two foursomes per person per day; a valid credit card is needed to book online; cancel or change with 24 hours' notice, or 3 hours for same-day play; late changes and no-shows can be charged a no-show fee per player; discounts are applied at check-in; bookings outside the window are by phone at the pre-book rate. The four pro shop phone numbers are from the same pages. The app states that a fee exists and never shows an amount.

Not City-published, shown as labelled suggestions: arrive 30 minutes before, and a typical 18-hole round of 4 h 15 min (255 minutes; 9 holes is half). Both are constants in `CheckInGuidance`.

Not known: the cart age and driver's-licence rule. Every course is `.notYetConfirmed`. To record a confirmed rule, edit one entry in `CoursePolicyData.cartRules`:

```swift
.creekAtQualchan: CartRule(status: .confirmed(CartRequirement(minimumAge: 25, requiresDriversLicence: true, sourceNote: "Pro shop", reviewedOn: "2027-01-05"))),
```

(The numbers above are an example of the shape only, not a fact.) A test proves the confirmed wording renders.

## Privacy

Saved tee times, feedback and failed booking attempts live in two JSON files in the app's Application Support folder, written atomically. Nothing is sent anywhere, and "Erase everything on this phone" removes them.

## Open questions for Dale and the City

1. What is the cart age and driver's-licence rule at each of the four courses, and who confirms it (City or each pro shop)?
2. What check-in lead time should the app suggest? 30 minutes is a placeholder.
3. What target round length should the pace card use? 4 h 15 min for 18 holes is a placeholder.
4. What are the same-day change rules in detail (for example, is the 3-hour notice measured from the tee time as the app assumes)?
5. May the app show the pro shop phone numbers as plain text only (it does, with no tap-to-call, because the guardrails forbid opening URLs)?

## Not verified here

The SwiftUI screens (`Policies/`, `Reservations/`, `Guidance/`, `Feedback/`, and small edits to Home, Play, Profile and `GolferSession`) could not be compiled on the Linux build box. They need a Mac build and the iPhone and iPhone Duo screenshot pass before anyone treats them as done. No UI tests were added.
