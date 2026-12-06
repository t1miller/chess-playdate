-- Lichess BOT accounts (see src/lichess.ts): a Playdate that plays as a bot
-- uses Lichess's Bot API instead of the Board API.

-- linking asked for the bot:play scope
ALTER TABLE lichess_link_codes ADD COLUMN bot INTEGER NOT NULL DEFAULT 0;
-- the linked account is a BOT account
ALTER TABLE lichess_links ADD COLUMN bot INTEGER NOT NULL DEFAULT 0;
