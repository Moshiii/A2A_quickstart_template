import os, json, time
from pathlib import Path
from typing import Tuple, Optional
from eth_account import Account
from web3 import Web3
from common import log_system_event, log_agent_activity, log_error
from dotenv import load_dotenv

# Load environment variables from .env if present
load_dotenv()

CHAIN_ID = 84532  # Base Sepolia (default)
WALLET_FILE = Path(__file__).parent / "wallet.json"
ABI_FILE = Path(__file__).parent / "abi" / "IdentityRegistry.json"
ISEK_NETWORK_NAME = os.getenv("ISEK_NETWORK_NAME", "ISEK test network")

def _get_w3() -> Web3:
    rpc_url = os.getenv("BASE_SEPOLIA_RPC_URL",)
    if not rpc_url:
        raise ValueError("BASE_SEPOLIA_RPC_URL is not set (e.g., https://sepolia.base.org)")
    w3 = Web3(Web3.HTTPProvider(rpc_url))
    try:
        if hasattr(w3, "is_connected"):
            if not w3.is_connected():
                raise ConnectionError(f"Failed to connect to RPC: {rpc_url}")
        else:
            _ = w3.eth.block_number
    except Exception as e:
        raise ConnectionError(f"RPC connection error ({rpc_url}): {e}")
    return w3

def _load_abi() -> list:
    if not ABI_FILE.exists():
        raise FileNotFoundError(f"ABI file not found: {ABI_FILE}")
    data = json.loads(ABI_FILE.read_text())
    if isinstance(data, dict) and "abi" in data:
        return data["abi"]
    if isinstance(data, list):
        return data
    raise ValueError("Invalid ABI file format; expected array or object with 'abi'")

def _ensure_wallet() -> Account:
    if WALLET_FILE.exists():
        data = json.loads(WALLET_FILE.read_text())
        priv = data["private_key"]
        if not priv.startswith("0x"):
            priv = "0x" + priv
        return Account.from_key(priv)
    acct = Account.create()
    WALLET_FILE.write_text(json.dumps({"private_key": acct.key.hex(), "address": acct.address}, indent=2))
    log_agent_activity("Identity", f"Wallet created {acct.address}")
    return acct

def _identity_contract(w3: Web3):
    addr = os.getenv("IDENTITY_REGISTRY_ADDRESS") or os.getenv("BASE_SEPOLIA_IDENTITY_REGISTRY_ADDRESS")
    if not addr:
        raise ValueError("Missing registry address. Set BASE_SEPOLIA_IDENTITY_REGISTRY_ADDRESS or IDENTITY_REGISTRY_ADDRESS")
    return w3.eth.contract(address=w3.to_checksum_address(addr), abi=_load_abi())

def _current_agent_id(contract, address: str) -> int:
    try:
        res = contract.functions.resolveByAddress(address).call()
        return int(res[0]) if res and int(res[0]) > 0 else 0
    except Exception:
        return 0

def _resolve_info(contract, address: str) -> tuple[int, Optional[str], Optional[str]]:
    try:
        res = contract.functions.resolveByAddress(address).call()
        if res and int(res[0]) > 0:
            agent_id = int(res[0])
            domain = res[1] if len(res) > 1 else None
            addr_out = res[2] if len(res) > 2 else None
            return agent_id, domain, addr_out
    except Exception:
        pass
    return 0, None, None

def _eip1559_fees(w3: Web3) -> dict:
    latest = w3.eth.get_block("latest")
    base = latest.get("baseFeePerGas")
    if base is None:
        return {"gasPrice": w3.eth.gas_price}
    max_priority = int(os.getenv("MAX_PRIORITY_FEE_GWEI", "1")) * 10**9
    max_fee = base * 2 + max_priority
    return {"maxFeePerGas": max_fee, "maxPriorityFeePerGas": max_priority}

def _register(contract, w3: Web3, acct: Account, domain: str) -> tuple[int, str]:
    fn = contract.functions.newAgent(domain, acct.address)
    gas = fn.estimate_gas({"from": acct.address})
    chain_id = int(os.getenv("BASE_SEPOLIA_CHAIN_ID", str(CHAIN_ID)))
    tx = fn.build_transaction({
        "from": acct.address,
        "nonce": w3.eth.get_transaction_count(acct.address),
        "chainId": chain_id,
        "gas": int(gas * 1.2),
        **_eip1559_fees(w3),
    })
    signed = Account.sign_transaction(tx, acct.key)
    raw = getattr(signed, "rawTransaction", getattr(signed, "raw_transaction", None))
    if raw is None:
        raise RuntimeError("Could not extract raw transaction bytes")
    txh = w3.eth.send_raw_transaction(raw)
    tx_hex = txh.hex()
    log_agent_activity("Identity", f"Submitted registration tx: {tx_hex} ({_tx_link(tx_hex)})")
    rcpt = w3.eth.wait_for_transaction_receipt(txh)
    if rcpt.status != 1:
        log_error("Identity registration transaction reverted")
        raise RuntimeError("Registration failed (transaction reverted)")
    try:
        logs = contract.events.AgentRegistered().process_receipt(rcpt)
        if logs:
            return int(logs[0]["args"]["agentId"]), tx_hex
    except Exception:
        pass
    # Retry resolving agentId with backoff
    for attempt in range(12):
        time.sleep(1.0)
        aid = _current_agent_id(contract, acct.address)
        if aid > 0:
            return aid, tx_hex
    log_error("Registration succeeded but agentId could not be resolved after retries")
    return 0, tx_hex

def ensure_identity(agent_name: str, agent_domain: str) -> Tuple[str, Optional[int], Optional[str]]:
    """
    Ensures: wallet.json exists (creates if missing), and the agent is registered.
    Returns: (wallet_address, agent_id or None if registry not configured)
    """
    log_system_event("ERC-8004 ISEK Identity", f"Starting wallet/registration check on {ISEK_NETWORK_NAME}")
    w3 = _get_w3()
    acct = _ensure_wallet()
    try:
        c = _identity_contract(w3)
    except Exception as e:
        log_system_event("ERC-8004 ISEK Identity", f"Registry not configured: {e}. Using wallet {acct.address}")
        return acct.address, None

    aid, reg_domain, reg_addr = _resolve_info(c, acct.address)
    if aid > 0:
        log_agent_activity("Identity", f"✅ {agent_name} already registered on {ISEK_NETWORK_NAME}. Agent ID: {aid}, Address: {reg_addr or acct.address}, Domain: {reg_domain}")
        return acct.address, aid, None

    # Domain must be agent base URL (no fallback to wallet address)
    effective_domain = agent_domain or os.getenv("AGENT_BASE_URL")
    if not effective_domain:
        log_error("Agent domain not configured (set AGENT_DOMAIN or AGENT_BASE_URL)")
        raise ValueError("Agent domain not configured. Set AGENT_DOMAIN or AGENT_BASE_URL")
    log_system_event("ERC-8004 ISEK Identity", f"Registering {agent_name} with domain {effective_domain} on {ISEK_NETWORK_NAME}")
    aid, tx_hex = _register(c, w3, acct, effective_domain)
    if aid > 0:
        log_agent_activity("Identity", f"✅ {agent_name} registered on {ISEK_NETWORK_NAME}. Agent ID: {aid}, Address: {acct.address}, Domain: {effective_domain}, Tx: {tx_hex}")
        return acct.address, aid, tx_hex
    # Final grace attempt after a short wait
    time.sleep(2.0)
    final_aid = _current_agent_id(c, acct.address)
    if final_aid > 0:
        log_agent_activity("Identity", f"✅ {agent_name} registered on {ISEK_NETWORK_NAME}. Agent ID: {final_aid}, Address: {acct.address}, Domain: {effective_domain}, Tx: {tx_hex}")
        return acct.address, final_aid, tx_hex
    log_error("Proceeding without resolved agentId. Registration tx was sent; will resolve later.")
    return acct.address, None, tx_hex

def _tx_link(tx_hex: str) -> str:
    return f"https://sepolia.basescan.org/tx/{tx_hex}"


