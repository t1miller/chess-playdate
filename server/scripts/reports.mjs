// Bug reports sent from the game (src/reports.ts), read from the deployed
// database with wrangler.
//
//   npm run reports              the newest 20: code, date, version, description
//   npm run reports -- KRQF      save report KRQF in reports/<date>-KRQF/
//   npm run reports -- --all 50  the newest 50
//
// A saved report has description.txt, meta.json, and data/ with the game's
// files under their own names (debuglog.json, gameSave.json, ...). Copying
// data/ into the Simulator's data folder replays the player's state:
//
//   cp reports/<date>-KRQF/data/*.json ~/Developer/PlaydateSDK/Disk/Data/com.trent.chess/
//
// (that replaces your own saved game there; online.json has no token, so
// online play needs a new name afterwards).
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const SERVER = join(dirname(fileURLToPath(import.meta.url)), "..");

function query(sql) {
  const out = execFileSync("npx", ["wrangler", "d1", "execute", "chess", "--remote", "--json", "--command", sql], {
    cwd: SERVER,
    encoding: "utf8",
    maxBuffer: 256 * 1024 * 1024,
    stdio: ["ignore", "pipe", "inherit"],
  });
  return JSON.parse(out)[0].results;
}

function date(ms) {
  return new Date(ms).toISOString().slice(0, 16).replace("T", " ");
}

function list(limit) {
  const rows = query(
    `SELECT code, created_at, version, size, description, json_extract(meta, '$.previousCleanExit') AS clean
     FROM reports ORDER BY created_at DESC LIMIT ${limit}`,
  );
  if (rows.length === 0) {
    console.log("No reports.");
    return;
  }
  for (const r of rows) {
    const crash = r.clean === 0 ? " crash" : "";
    const first = (r.description || "(no description)").split("\n")[0].slice(0, 60);
    console.log(`${r.code}  ${date(r.created_at)}  v${r.version ?? "?"}${crash}  ${Math.round(r.size / 1024)} KB  ${first}`);
  }
  console.log("\nnpm run reports -- <code> saves one.");
}

function save(code) {
  const rows = query(`SELECT * FROM reports WHERE code = '${code}' ORDER BY created_at DESC`);
  if (rows.length === 0) {
    console.log(`No report ${code}.`);
    process.exitCode = 1;
    return;
  }
  for (const r of rows) {
    const dir = join(SERVER, "reports", `${new Date(r.created_at).toISOString().slice(0, 10)}-${code}-${r.id.slice(0, 4)}`);
    const data = join(dir, "data");
    mkdirSync(data, { recursive: true });
    writeFileSync(join(dir, "description.txt"), `${r.description || "(no description)"}\n`);
    writeFileSync(join(dir, "meta.json"), `${JSON.stringify(JSON.parse(r.meta), null, 2)}\n`);
    for (const [name, contents] of Object.entries(JSON.parse(r.files))) {
      writeFileSync(join(data, `${name}.json`), `${JSON.stringify(contents, null, 2)}\n`);
    }
    console.log(`Saved ${dir}`);
    console.log(`  replay it in the Simulator: cp "${data}"/*.json ~/Developer/PlaydateSDK/Disk/Data/com.trent.chess/`);
  }
}

const args = process.argv.slice(2);
if (args[0] === "--all") {
  list(Math.max(1, Math.min(500, Number(args[1]) || 20)));
} else if (args[0]) {
  const code = args[0].toUpperCase();
  if (!/^[A-Z]{4}$/.test(code)) {
    console.error("A report code is 4 letters, e.g. KRQF");
    process.exit(2);
  }
  save(code);
} else {
  list(20);
}
