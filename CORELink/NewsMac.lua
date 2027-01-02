-- CORELink/NewsMac.lua: a keyed check value for what one guild's client whispers to another's.
-- HMAC-SHA-256 with the link channel's name and password as the key. Linked guilds share both, so a client of
-- a linked guild can make and check the value, and a player who knows neither cannot: that is what "from a
-- linked guild" means for announcements (NewsLink.lua). Written against the game's bit library; without it
-- NS.NewsMac returns nil and nothing is sent or taken.
-- Provides NS.Sha256, NS.Hmac, NS.NewsMac.
local _, NS = ...
local bit = bit
local band, bor, bxor, bnot = bit and bit.band, bit and bit.bor, bit and bit.bxor, bit and bit.bnot
local rshift, lshift = bit and bit.rshift, bit and bit.lshift
local TWO32 = 4294967296

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

-- The bit library may answer with a negative number for a set top bit: every result is brought back to 0..2^32-1.
local function U(x) return x % TWO32 end
local function Rot(x, n) return U(bor(rshift(x, n), lshift(x, 32 - n))) end

-- The 64 words of one 64-byte block.
local function Schedule(msg, at)
  local w = {}
  for i = 0, 15 do
    local a, b, c, d = msg:byte(at + i * 4, at + i * 4 + 3)
    w[i + 1] = a * 16777216 + b * 65536 + c * 256 + d
  end
  for i = 17, 64 do
    local x, y = w[i - 15], w[i - 2]
    local s0 = U(bxor(Rot(x, 7), Rot(x, 18), rshift(x, 3)))
    local s1 = U(bxor(Rot(y, 17), Rot(y, 19), rshift(y, 10)))
    w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % TWO32
  end
  return w
end

local function Block(h, msg, at)
  local w = Schedule(msg, at)
  local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
  for i = 1, 64 do
    local s1 = U(bxor(Rot(e, 6), Rot(e, 11), Rot(e, 25)))
    local ch = U(bxor(band(e, f), band(U(bnot(e)), g)))
    local t1 = (hh + s1 + ch + K[i] + w[i]) % TWO32
    local s0 = U(bxor(Rot(a, 2), Rot(a, 13), Rot(a, 22)))
    local maj = U(bxor(band(a, b), band(a, c), band(b, c)))
    hh, g, f, e, d, c, b, a = g, f, e, (d + t1) % TWO32, c, b, a, (t1 + s0 + maj) % TWO32
  end
  h[1], h[2], h[3], h[4] = (h[1] + a) % TWO32, (h[2] + b) % TWO32, (h[3] + c) % TWO32, (h[4] + d) % TWO32
  h[5], h[6], h[7], h[8] = (h[5] + e) % TWO32, (h[6] + f) % TWO32, (h[7] + g) % TWO32, (h[8] + hh) % TWO32
end

-- The 32 bytes of SHA-256 of a string (at most a few thousand bytes: the length is written in four bytes).
function NS.Sha256(msg)
  local h = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
  local bits = #msg * 8
  msg = msg .. "\128" .. string.rep("\0", (55 - #msg) % 64) .. "\0\0\0\0"
    .. string.char(math.floor(bits / 16777216) % 256, math.floor(bits / 65536) % 256,
      math.floor(bits / 256) % 256, bits % 256)
  for at = 1, #msg, 64 do Block(h, msg, at) end
  local out = {}
  for i = 1, 8 do
    local x = h[i]
    out[i] = string.char(math.floor(x / 16777216), math.floor(x / 65536) % 256, math.floor(x / 256) % 256, x % 256)
  end
  return table.concat(out)
end

local function Pad(key, with)
  return (key:gsub(".", function(c) return string.char(U(bxor(c:byte(), with))) end))
end

-- HMAC-SHA-256, as hex.
function NS.Hmac(key, text)
  if #key > 64 then key = NS.Sha256(key) end
  key = key .. string.rep("\0", 64 - #key)
  local sum = NS.Sha256(Pad(key, 0x5c) .. NS.Sha256(Pad(key, 0x36) .. text))
  return (sum:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

-- The check value for a message between linked guilds: 16 hex characters, or nil when there is no link
-- channel set or no bit library. The channel's name counts without its capitals, as the game joins it.
function NS.NewsMac(text)
  local db = NS.db
  if not band or not db or type(db.channel) ~= "string" or db.channel == "" then return nil end
  return NS.Hmac(db.channel:lower() .. "\n" .. (db.password or ""), text):sub(1, 16)
end
