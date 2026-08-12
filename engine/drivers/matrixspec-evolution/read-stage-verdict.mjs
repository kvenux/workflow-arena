import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const [matrixRoot, statePath, artifactPath, stageKey] = process.argv.slice(2);
if (!matrixRoot || !statePath || !artifactPath || !stageKey) {
    throw new Error("Usage: read-stage-verdict.mjs <matrix-root> <state-path> <artifact-path> <stage-key>");
}

const modulePath = path.join(matrixRoot, "src", "stage-verdict.js");
const { parseStageVerdict } = await import(pathToFileURL(modulePath));
const state = JSON.parse(fs.readFileSync(statePath, "utf8"));
const content = fs.readFileSync(artifactPath, "utf8");
const verdict = parseStageVerdict(stageKey, content, {
    formal: true,
    stages: state.workflow?.stages
});

process.stdout.write(JSON.stringify(verdict));
