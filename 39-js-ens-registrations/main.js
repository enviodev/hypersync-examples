import { Decoder, HypersyncClient } from "@envio-dev/hypersync-client";
import { keccak256, toHex } from "viem";

const apiToken = process.env.ENVIO_API_TOKEN;
if (!apiToken) {
  console.error("Missing ENVIO_API_TOKEN. https://docs.envio.dev/docs/HyperSync/api-tokens");
  process.exit(1);
}

// Two controller generations. The current one splits the price into
// baseCost + premium and adds a referrer.
const SIGNATURE_V2 =
  "NameRegistered(string name,bytes32 indexed label,address indexed owner,uint256 cost,uint256 expires)";
const SIGNATURE_V3 =
  "NameRegistered(string label,bytes32 indexed labelhash,address indexed owner,uint256 baseCost,uint256 premium,uint256 expires,bytes32 referrer)";
const TOPIC_V2 = keccak256(toHex("NameRegistered(string,bytes32,address,uint256,uint256)"));
const TOPIC_V3 = keccak256(toHex("NameRegistered(string,bytes32,address,uint256,uint256,uint256,bytes32)"));
const controllerAddress = process.env.CONTROLLER_ADDRESS;
const client = new HypersyncClient({
  url: process.env.HYPERSYNC_URL || "https://eth.hypersync.xyz",
  apiToken,
});

const height = await client.getHeight();
const safeHeight = Math.max(0, height - Number(process.env.CONFIRMATIONS || 12));
const query = {
  fromBlock: Math.max(0, safeHeight - Number(process.env.BLOCK_WINDOW || 100_000)),
  toBlock: safeHeight,
  logs: [{
    ...(controllerAddress ? { address: [controllerAddress] } : {}),
    topics: [[TOPIC_V2, TOPIC_V3]],
  }],
  fieldSelection: {
    log: [
      "Address",
      "BlockNumber",
      "TransactionHash",
      "Topic0",
      "Topic1",
      "Topic2",
      "Data",
    ],
  },
};

const result = await client.collect(query, {});
const decoded = await Decoder.fromSignatures([SIGNATURE_V2, SIGNATURE_V3]).decodeLogs(result.data.logs);
const registrations = decoded.flatMap((event, index) => {
  if (!event) return [];
  const log = result.data.logs[index];
  // V2 body: name, cost, expires. V3 body: label, baseCost, premium, expires, referrer.
  const isV3 = log.topics[0] === TOPIC_V3;
  const amount = (i) => BigInt(event.body[i]?.val?.toString() || "0");
  return [{
    block: log.blockNumber,
    controller: log.address,
    name: `${event.body[0]?.val}.eth`,
    owner: event.indexed[1]?.val?.toString(),
    costEth: formatEther(isV3 ? amount(1) + amount(2) : amount(1)),
    expires: new Date(Number(event.body[isV3 ? 3 : 2]?.val || 0) * 1_000).toISOString(),
    transaction: log.transactionHash,
  }];
});

console.table(registrations.slice(0, Number(process.env.MAX_RESULTS || 15)));
console.log(`Done. registrations=${registrations.length}`);

function formatEther(value) {
  const whole = value / 10n ** 18n;
  const fraction = (value % 10n ** 18n).toString().padStart(18, "0").slice(0, 6);
  return `${whole}.${fraction}`;
}
