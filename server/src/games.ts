// Game kinds and stake rules, mirroring GameKind.swift (raw values) and StakeRules in GameEngine.swift.
export const GAME_KINDS = ["nassau", "skins", "matchPlay", "stableford", "bestBall", "wolf"] as const;
export type GameKind = (typeof GAME_KINDS)[number];

/** $1,000.00 in cents, the same cap as StakeRules.maxCents and the database CHECK. */
export const MAX_STAKE_CENTS = 100_000;
export const MAX_OUTING_PLAYERS = 8;
export const STAKE_TOO_LARGE_MESSAGE = "A stake can be at most $1,000.00 (100000 cents). Lower it and try again.";

export const SCORING_BASIS = "gross-stroke-index-pending";
export const SCORING_BASIS_LABEL = "Gross (stroke index pending)";

export const HANDICAP_RANGES = ["zeroToFive", "sixToTen", "elevenToFifteen", "sixteenToTwenty", "twentyOnePlus", "justGettingStarted"] as const;
export type HandicapRange = (typeof HANDICAP_RANGES)[number];

export const CLUBS = [
  "driver", "wood3", "wood5", "wood7", "hybrid3", "hybrid4", "hybrid5", "hybrid6",
  "iron3", "iron4", "iron5", "iron6", "iron7", "iron8", "iron9",
  "pitchingWedge", "gapWedge", "sandWedge", "lobWedge", "putter",
] as const;
export type Club = (typeof CLUBS)[number];
