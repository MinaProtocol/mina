--
-- PostgreSQL database dump
--

-- Dumped from database version 14.25 (Debian 14.25-1.pgdg13+1)
-- Dumped by pg_dump version 14.18 (Ubuntu 14.18-0ubuntu0.22.04.1)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: authorization_kind_type; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.authorization_kind_type AS ENUM (
    'None_given',
    'Signature',
    'Proof'
);


ALTER TYPE public.authorization_kind_type OWNER TO postgres;

--
-- Name: chain_status_type; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.chain_status_type AS ENUM (
    'canonical',
    'orphaned',
    'pending'
);


ALTER TYPE public.chain_status_type OWNER TO postgres;

--
-- Name: internal_command_type; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.internal_command_type AS ENUM (
    'fee_transfer_via_coinbase',
    'fee_transfer',
    'coinbase'
);


ALTER TYPE public.internal_command_type OWNER TO postgres;

--
-- Name: may_use_token; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.may_use_token AS ENUM (
    'No',
    'ParentsOwnToken',
    'InheritFromParent'
);


ALTER TYPE public.may_use_token OWNER TO postgres;

--
-- Name: transaction_status; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.transaction_status AS ENUM (
    'applied',
    'failed'
);


ALTER TYPE public.transaction_status OWNER TO postgres;

--
-- Name: user_command_type; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.user_command_type AS ENUM (
    'payment',
    'delegation'
);


ALTER TYPE public.user_command_type OWNER TO postgres;

--
-- Name: zkapp_auth_required_type; Type: TYPE; Schema: public; Owner: postgres
--

CREATE TYPE public.zkapp_auth_required_type AS ENUM (
    'none',
    'either',
    'proof',
    'signature',
    'both',
    'impossible'
);


ALTER TYPE public.zkapp_auth_required_type OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: account_identifiers; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.account_identifiers (
    id integer NOT NULL,
    public_key_id integer NOT NULL,
    token_id integer NOT NULL
);
ALTER TABLE ONLY public.account_identifiers ALTER COLUMN id SET (pg_attver=97225520);
ALTER TABLE ONLY public.account_identifiers ALTER COLUMN public_key_id SET (pg_attver=97225520);
ALTER TABLE ONLY public.account_identifiers ALTER COLUMN token_id SET (pg_attver=97225520);


ALTER TABLE public.account_identifiers OWNER TO postgres;

--
-- Name: account_identifiers_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.account_identifiers_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.account_identifiers_id_seq OWNER TO postgres;

--
-- Name: account_identifiers_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.account_identifiers_id_seq OWNED BY public.account_identifiers.id;


--
-- Name: accounts_accessed; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.accounts_accessed (
    ledger_index integer NOT NULL,
    block_id integer NOT NULL,
    account_identifier_id integer NOT NULL,
    token_symbol_id integer NOT NULL,
    balance text NOT NULL,
    nonce bigint NOT NULL,
    receipt_chain_hash text NOT NULL,
    delegate_id integer,
    voting_for_id integer NOT NULL,
    timing_id integer,
    permissions_id integer NOT NULL,
    zkapp_id integer
);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN ledger_index SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN block_id SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN account_identifier_id SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN token_symbol_id SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN balance SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN nonce SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN receipt_chain_hash SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN delegate_id SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN voting_for_id SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN timing_id SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN permissions_id SET (pg_attver=98683568);
ALTER TABLE ONLY public.accounts_accessed ALTER COLUMN zkapp_id SET (pg_attver=98683568);


ALTER TABLE public.accounts_accessed OWNER TO postgres;

--
-- Name: accounts_created; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.accounts_created (
    block_id integer NOT NULL,
    account_identifier_id integer NOT NULL,
    creation_fee text NOT NULL
);
ALTER TABLE ONLY public.accounts_created ALTER COLUMN block_id SET (pg_attver=98742896);
ALTER TABLE ONLY public.accounts_created ALTER COLUMN account_identifier_id SET (pg_attver=98742896);
ALTER TABLE ONLY public.accounts_created ALTER COLUMN creation_fee SET (pg_attver=98742896);


ALTER TABLE public.accounts_created OWNER TO postgres;

--
-- Name: blocks; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.blocks (
    id integer NOT NULL,
    state_hash text NOT NULL,
    parent_id integer,
    parent_hash text NOT NULL,
    creator_id integer NOT NULL,
    block_winner_id integer NOT NULL,
    last_vrf_output text NOT NULL,
    snarked_ledger_hash_id integer NOT NULL,
    staking_epoch_data_id integer NOT NULL,
    next_epoch_data_id integer NOT NULL,
    min_window_density bigint NOT NULL,
    sub_window_densities bigint[] NOT NULL,
    total_currency text NOT NULL,
    ledger_hash text NOT NULL,
    height bigint NOT NULL,
    global_slot_since_hard_fork bigint NOT NULL,
    global_slot_since_genesis bigint NOT NULL,
    protocol_version_id integer NOT NULL,
    proposed_protocol_version_id integer,
    "timestamp" text NOT NULL,
    chain_status public.chain_status_type NOT NULL
);
ALTER TABLE ONLY public.blocks ALTER COLUMN id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN state_hash SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN parent_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN parent_hash SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN creator_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN block_winner_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN last_vrf_output SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN snarked_ledger_hash_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN staking_epoch_data_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN next_epoch_data_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN min_window_density SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN sub_window_densities SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN total_currency SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN ledger_hash SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN height SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN global_slot_since_hard_fork SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN global_slot_since_genesis SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN protocol_version_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN proposed_protocol_version_id SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN "timestamp" SET (pg_attver=98616064);
ALTER TABLE ONLY public.blocks ALTER COLUMN chain_status SET (pg_attver=98616064);


ALTER TABLE public.blocks OWNER TO postgres;

--
-- Name: blocks_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.blocks_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.blocks_id_seq OWNER TO postgres;

--
-- Name: blocks_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.blocks_id_seq OWNED BY public.blocks.id;


--
-- Name: blocks_internal_commands; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.blocks_internal_commands (
    block_id integer NOT NULL,
    internal_command_id integer NOT NULL,
    sequence_no integer NOT NULL,
    secondary_sequence_no integer NOT NULL,
    status public.transaction_status NOT NULL,
    failure_reason text
);
ALTER TABLE ONLY public.blocks_internal_commands ALTER COLUMN block_id SET (pg_attver=98801608);
ALTER TABLE ONLY public.blocks_internal_commands ALTER COLUMN internal_command_id SET (pg_attver=98801608);
ALTER TABLE ONLY public.blocks_internal_commands ALTER COLUMN sequence_no SET (pg_attver=98801608);
ALTER TABLE ONLY public.blocks_internal_commands ALTER COLUMN secondary_sequence_no SET (pg_attver=98801608);
ALTER TABLE ONLY public.blocks_internal_commands ALTER COLUMN status SET (pg_attver=98801608);
ALTER TABLE ONLY public.blocks_internal_commands ALTER COLUMN failure_reason SET (pg_attver=98801608);


ALTER TABLE public.blocks_internal_commands OWNER TO postgres;

--
-- Name: blocks_user_commands; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.blocks_user_commands (
    block_id integer NOT NULL,
    user_command_id integer NOT NULL,
    sequence_no integer NOT NULL,
    status public.transaction_status NOT NULL,
    failure_reason text
);
ALTER TABLE ONLY public.blocks_user_commands ALTER COLUMN block_id SET (pg_attver=98770344);
ALTER TABLE ONLY public.blocks_user_commands ALTER COLUMN user_command_id SET (pg_attver=98770344);
ALTER TABLE ONLY public.blocks_user_commands ALTER COLUMN sequence_no SET (pg_attver=98770344);
ALTER TABLE ONLY public.blocks_user_commands ALTER COLUMN status SET (pg_attver=98770344);
ALTER TABLE ONLY public.blocks_user_commands ALTER COLUMN failure_reason SET (pg_attver=98770344);


ALTER TABLE public.blocks_user_commands OWNER TO postgres;

--
-- Name: blocks_zkapp_commands; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.blocks_zkapp_commands (
    block_id integer NOT NULL,
    zkapp_command_id integer NOT NULL,
    sequence_no integer NOT NULL,
    status public.transaction_status NOT NULL,
    failure_reasons_ids integer[]
);
ALTER TABLE ONLY public.blocks_zkapp_commands ALTER COLUMN block_id SET (pg_attver=98837952);
ALTER TABLE ONLY public.blocks_zkapp_commands ALTER COLUMN zkapp_command_id SET (pg_attver=98837952);
ALTER TABLE ONLY public.blocks_zkapp_commands ALTER COLUMN sequence_no SET (pg_attver=98837952);
ALTER TABLE ONLY public.blocks_zkapp_commands ALTER COLUMN status SET (pg_attver=98837952);
ALTER TABLE ONLY public.blocks_zkapp_commands ALTER COLUMN failure_reasons_ids SET (pg_attver=98837952);


ALTER TABLE public.blocks_zkapp_commands OWNER TO postgres;

--
-- Name: epoch_data; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.epoch_data (
    id integer NOT NULL,
    seed text NOT NULL,
    ledger_hash_id integer NOT NULL,
    total_currency text NOT NULL,
    start_checkpoint text NOT NULL,
    lock_checkpoint text NOT NULL,
    epoch_length bigint NOT NULL
);
ALTER TABLE ONLY public.epoch_data ALTER COLUMN id SET (pg_attver=98557016);
ALTER TABLE ONLY public.epoch_data ALTER COLUMN seed SET (pg_attver=98557016);
ALTER TABLE ONLY public.epoch_data ALTER COLUMN ledger_hash_id SET (pg_attver=98557016);
ALTER TABLE ONLY public.epoch_data ALTER COLUMN total_currency SET (pg_attver=98557016);
ALTER TABLE ONLY public.epoch_data ALTER COLUMN start_checkpoint SET (pg_attver=98557016);
ALTER TABLE ONLY public.epoch_data ALTER COLUMN lock_checkpoint SET (pg_attver=98557016);
ALTER TABLE ONLY public.epoch_data ALTER COLUMN epoch_length SET (pg_attver=98557016);


ALTER TABLE public.epoch_data OWNER TO postgres;

--
-- Name: epoch_data_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.epoch_data_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.epoch_data_id_seq OWNER TO postgres;

--
-- Name: epoch_data_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.epoch_data_id_seq OWNED BY public.epoch_data.id;


--
-- Name: genesis_accounts; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.genesis_accounts (
    genesis_height bigint NOT NULL,
    public_key text NOT NULL,
    token text NOT NULL,
    balance text NOT NULL,
    nonce bigint NOT NULL,
    initial_minimum_balance text,
    cliff_time bigint,
    cliff_amount text,
    vesting_period bigint,
    vesting_increment text
);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN genesis_height SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN public_key SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN token SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN balance SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN nonce SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN initial_minimum_balance SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN cliff_time SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN cliff_amount SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN vesting_period SET (pg_attver=98868760);
ALTER TABLE ONLY public.genesis_accounts ALTER COLUMN vesting_increment SET (pg_attver=98868760);


ALTER TABLE public.genesis_accounts OWNER TO postgres;

--
-- Name: internal_commands; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.internal_commands (
    id integer NOT NULL,
    command_type public.internal_command_type NOT NULL,
    receiver_id integer NOT NULL,
    fee text NOT NULL,
    hash text NOT NULL
);
ALTER TABLE ONLY public.internal_commands ALTER COLUMN id SET (pg_attver=97365376);
ALTER TABLE ONLY public.internal_commands ALTER COLUMN command_type SET (pg_attver=97365376);
ALTER TABLE ONLY public.internal_commands ALTER COLUMN receiver_id SET (pg_attver=97365376);
ALTER TABLE ONLY public.internal_commands ALTER COLUMN fee SET (pg_attver=97365376);
ALTER TABLE ONLY public.internal_commands ALTER COLUMN hash SET (pg_attver=97365376);


ALTER TABLE public.internal_commands OWNER TO postgres;

--
-- Name: internal_commands_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.internal_commands_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.internal_commands_id_seq OWNER TO postgres;

--
-- Name: internal_commands_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.internal_commands_id_seq OWNED BY public.internal_commands.id;


--
-- Name: protocol_versions; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.protocol_versions (
    id integer NOT NULL,
    transaction integer NOT NULL,
    network integer NOT NULL,
    patch integer NOT NULL
);
ALTER TABLE ONLY public.protocol_versions ALTER COLUMN id SET (pg_attver=98588008);
ALTER TABLE ONLY public.protocol_versions ALTER COLUMN transaction SET (pg_attver=98588008);
ALTER TABLE ONLY public.protocol_versions ALTER COLUMN network SET (pg_attver=98588008);
ALTER TABLE ONLY public.protocol_versions ALTER COLUMN patch SET (pg_attver=98588008);


ALTER TABLE public.protocol_versions OWNER TO postgres;

--
-- Name: protocol_versions_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.protocol_versions_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.protocol_versions_id_seq OWNER TO postgres;

--
-- Name: protocol_versions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.protocol_versions_id_seq OWNED BY public.protocol_versions.id;


--
-- Name: public_keys; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.public_keys (
    id integer NOT NULL,
    value text NOT NULL
);
ALTER TABLE ONLY public.public_keys ALTER COLUMN id SET (pg_attver=97064384);
ALTER TABLE ONLY public.public_keys ALTER COLUMN value SET (pg_attver=97064384);


ALTER TABLE public.public_keys OWNER TO postgres;

--
-- Name: public_keys_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.public_keys_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.public_keys_id_seq OWNER TO postgres;

--
-- Name: public_keys_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.public_keys_id_seq OWNED BY public.public_keys.id;


--
-- Name: snarked_ledger_hashes; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.snarked_ledger_hashes (
    id integer NOT NULL,
    value text NOT NULL
);
ALTER TABLE ONLY public.snarked_ledger_hashes ALTER COLUMN id SET (pg_attver=97277544);
ALTER TABLE ONLY public.snarked_ledger_hashes ALTER COLUMN value SET (pg_attver=97277544);


ALTER TABLE public.snarked_ledger_hashes OWNER TO postgres;

--
-- Name: snarked_ledger_hashes_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.snarked_ledger_hashes_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.snarked_ledger_hashes_id_seq OWNER TO postgres;

--
-- Name: snarked_ledger_hashes_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.snarked_ledger_hashes_id_seq OWNED BY public.snarked_ledger_hashes.id;


--
-- Name: timing_info; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.timing_info (
    id integer NOT NULL,
    account_identifier_id integer NOT NULL,
    initial_minimum_balance text NOT NULL,
    cliff_time bigint NOT NULL,
    cliff_amount text NOT NULL,
    vesting_period bigint NOT NULL,
    vesting_increment text NOT NULL
);
ALTER TABLE ONLY public.timing_info ALTER COLUMN id SET (pg_attver=97250840);
ALTER TABLE ONLY public.timing_info ALTER COLUMN account_identifier_id SET (pg_attver=97250840);
ALTER TABLE ONLY public.timing_info ALTER COLUMN initial_minimum_balance SET (pg_attver=97250840);
ALTER TABLE ONLY public.timing_info ALTER COLUMN cliff_time SET (pg_attver=97250840);
ALTER TABLE ONLY public.timing_info ALTER COLUMN cliff_amount SET (pg_attver=97250840);
ALTER TABLE ONLY public.timing_info ALTER COLUMN vesting_period SET (pg_attver=97250840);
ALTER TABLE ONLY public.timing_info ALTER COLUMN vesting_increment SET (pg_attver=97250840);


ALTER TABLE public.timing_info OWNER TO postgres;

--
-- Name: timing_info_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.timing_info_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.timing_info_id_seq OWNER TO postgres;

--
-- Name: timing_info_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.timing_info_id_seq OWNED BY public.timing_info.id;


--
-- Name: token_symbols; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.token_symbols (
    id integer NOT NULL,
    value bytea NOT NULL
);
ALTER TABLE ONLY public.token_symbols ALTER COLUMN id SET (pg_attver=97185600);
ALTER TABLE ONLY public.token_symbols ALTER COLUMN value SET (pg_attver=97185600);


ALTER TABLE public.token_symbols OWNER TO postgres;

--
-- Name: token_symbols_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.token_symbols_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.token_symbols_id_seq OWNER TO postgres;

--
-- Name: token_symbols_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.token_symbols_id_seq OWNED BY public.token_symbols.id;


--
-- Name: tokens; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.tokens (
    id integer NOT NULL,
    value text NOT NULL,
    owner_public_key_id integer,
    owner_token_id integer
);
ALTER TABLE ONLY public.tokens ALTER COLUMN id SET (pg_attver=97141920);
ALTER TABLE ONLY public.tokens ALTER COLUMN value SET (pg_attver=97141920);
ALTER TABLE ONLY public.tokens ALTER COLUMN owner_public_key_id SET (pg_attver=97141920);
ALTER TABLE ONLY public.tokens ALTER COLUMN owner_token_id SET (pg_attver=97141920);


ALTER TABLE public.tokens OWNER TO postgres;

--
-- Name: tokens_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.tokens_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.tokens_id_seq OWNER TO postgres;

--
-- Name: tokens_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.tokens_id_seq OWNED BY public.tokens.id;


--
-- Name: user_commands; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.user_commands (
    id integer NOT NULL,
    command_type public.user_command_type NOT NULL,
    fee_payer_id integer NOT NULL,
    source_id integer NOT NULL,
    receiver_id integer NOT NULL,
    nonce bigint NOT NULL,
    amount text,
    fee text NOT NULL,
    valid_until bigint,
    memo text NOT NULL,
    hash text NOT NULL
);
ALTER TABLE ONLY public.user_commands ALTER COLUMN id SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN command_type SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN fee_payer_id SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN source_id SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN receiver_id SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN nonce SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN amount SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN fee SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN valid_until SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN memo SET (pg_attver=97304456);
ALTER TABLE ONLY public.user_commands ALTER COLUMN hash SET (pg_attver=97304456);


ALTER TABLE public.user_commands OWNER TO postgres;

--
-- Name: user_commands_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.user_commands_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.user_commands_id_seq OWNER TO postgres;

--
-- Name: user_commands_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.user_commands_id_seq OWNED BY public.user_commands.id;


--
-- Name: voting_for; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.voting_for (
    id integer NOT NULL,
    value text NOT NULL
);
ALTER TABLE ONLY public.voting_for ALTER COLUMN id SET (pg_attver=97393664);
ALTER TABLE ONLY public.voting_for ALTER COLUMN value SET (pg_attver=97393664);


ALTER TABLE public.voting_for OWNER TO postgres;

--
-- Name: voting_for_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.voting_for_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.voting_for_id_seq OWNER TO postgres;

--
-- Name: voting_for_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.voting_for_id_seq OWNED BY public.voting_for.id;


--
-- Name: zkapp_account_precondition; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_account_precondition (
    id integer NOT NULL,
    balance_id integer,
    nonce_id integer,
    receipt_chain_hash text,
    delegate_id integer,
    state_id integer NOT NULL,
    action_state_id integer,
    proved_state boolean,
    is_new boolean
);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN id SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN balance_id SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN nonce_id SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN receipt_chain_hash SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN delegate_id SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN state_id SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN action_state_id SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN proved_state SET (pg_attver=98109216);
ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN is_new SET (pg_attver=98109216);


ALTER TABLE public.zkapp_account_precondition OWNER TO postgres;

--
-- Name: zkapp_account_precondition_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_account_precondition_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_account_precondition_id_seq OWNER TO postgres;

--
-- Name: zkapp_account_precondition_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_account_precondition_id_seq OWNED BY public.zkapp_account_precondition.id;


--
-- Name: zkapp_account_update; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_account_update (
    id integer NOT NULL,
    body_id integer NOT NULL
);
ALTER TABLE ONLY public.zkapp_account_update ALTER COLUMN id SET (pg_attver=98486864);
ALTER TABLE ONLY public.zkapp_account_update ALTER COLUMN body_id SET (pg_attver=98486864);


ALTER TABLE public.zkapp_account_update OWNER TO postgres;

--
-- Name: zkapp_account_update_body; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_account_update_body (
    id integer NOT NULL,
    account_identifier_id integer NOT NULL,
    update_id integer NOT NULL,
    balance_change text NOT NULL,
    increment_nonce boolean NOT NULL,
    events_id integer,
    actions_id integer,
    call_data_id integer NOT NULL,
    call_depth integer NOT NULL,
    zkapp_network_precondition_id integer NOT NULL,
    zkapp_account_precondition_id integer NOT NULL,
    zkapp_valid_while_precondition_id integer,
    use_full_commitment boolean NOT NULL,
    implicit_account_creation_fee boolean NOT NULL,
    may_use_token public.may_use_token NOT NULL,
    authorization_kind public.authorization_kind_type NOT NULL,
    verification_key_hash_id integer
);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN account_identifier_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN update_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN balance_change SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN increment_nonce SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN events_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN actions_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN call_data_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN call_depth SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN zkapp_network_precondition_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN zkapp_account_precondition_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN zkapp_valid_while_precondition_id SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN use_full_commitment SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN implicit_account_creation_fee SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN may_use_token SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN authorization_kind SET (pg_attver=98421888);
ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN verification_key_hash_id SET (pg_attver=98421888);


ALTER TABLE public.zkapp_account_update_body OWNER TO postgres;

--
-- Name: zkapp_account_update_body_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_account_update_body_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_account_update_body_id_seq OWNER TO postgres;

--
-- Name: zkapp_account_update_body_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_account_update_body_id_seq OWNED BY public.zkapp_account_update_body.id;


--
-- Name: zkapp_account_update_failures; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_account_update_failures (
    id integer NOT NULL,
    index integer NOT NULL,
    failures text[] NOT NULL
);
ALTER TABLE ONLY public.zkapp_account_update_failures ALTER COLUMN id SET (pg_attver=98504504);
ALTER TABLE ONLY public.zkapp_account_update_failures ALTER COLUMN index SET (pg_attver=98504504);
ALTER TABLE ONLY public.zkapp_account_update_failures ALTER COLUMN failures SET (pg_attver=98504504);


ALTER TABLE public.zkapp_account_update_failures OWNER TO postgres;

--
-- Name: zkapp_account_update_failures_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_account_update_failures_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_account_update_failures_id_seq OWNER TO postgres;

--
-- Name: zkapp_account_update_failures_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_account_update_failures_id_seq OWNED BY public.zkapp_account_update_failures.id;


--
-- Name: zkapp_account_update_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_account_update_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_account_update_id_seq OWNER TO postgres;

--
-- Name: zkapp_account_update_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_account_update_id_seq OWNED BY public.zkapp_account_update.id;


--
-- Name: zkapp_accounts; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_accounts (
    id integer NOT NULL,
    app_state_id integer NOT NULL,
    verification_key_id integer,
    zkapp_version bigint NOT NULL,
    action_state_id integer NOT NULL,
    last_action_slot bigint NOT NULL,
    proved_state boolean NOT NULL,
    zkapp_uri_id integer NOT NULL
);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN id SET (pg_attver=98175808);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN app_state_id SET (pg_attver=98175808);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN verification_key_id SET (pg_attver=98175808);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN zkapp_version SET (pg_attver=98175808);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN action_state_id SET (pg_attver=98175808);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN last_action_slot SET (pg_attver=98175808);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN proved_state SET (pg_attver=98175808);
ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN zkapp_uri_id SET (pg_attver=98175808);


ALTER TABLE public.zkapp_accounts OWNER TO postgres;

--
-- Name: zkapp_accounts_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_accounts_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_accounts_id_seq OWNER TO postgres;

--
-- Name: zkapp_accounts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_accounts_id_seq OWNED BY public.zkapp_accounts.id;


--
-- Name: zkapp_action_states; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_action_states (
    id integer NOT NULL,
    element0 integer NOT NULL,
    element1 integer NOT NULL,
    element2 integer NOT NULL,
    element3 integer NOT NULL,
    element4 integer NOT NULL
);
ALTER TABLE ONLY public.zkapp_action_states ALTER COLUMN id SET (pg_attver=97815304);
ALTER TABLE ONLY public.zkapp_action_states ALTER COLUMN element0 SET (pg_attver=97815304);
ALTER TABLE ONLY public.zkapp_action_states ALTER COLUMN element1 SET (pg_attver=97815304);
ALTER TABLE ONLY public.zkapp_action_states ALTER COLUMN element2 SET (pg_attver=97815304);
ALTER TABLE ONLY public.zkapp_action_states ALTER COLUMN element3 SET (pg_attver=97815304);
ALTER TABLE ONLY public.zkapp_action_states ALTER COLUMN element4 SET (pg_attver=97815304);


ALTER TABLE public.zkapp_action_states OWNER TO postgres;

--
-- Name: zkapp_action_states_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_action_states_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_action_states_id_seq OWNER TO postgres;

--
-- Name: zkapp_action_states_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_action_states_id_seq OWNED BY public.zkapp_action_states.id;


--
-- Name: zkapp_amount_bounds; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_amount_bounds (
    id integer NOT NULL,
    amount_lower_bound text NOT NULL,
    amount_upper_bound text NOT NULL
);
ALTER TABLE ONLY public.zkapp_amount_bounds ALTER COLUMN id SET (pg_attver=98245696);
ALTER TABLE ONLY public.zkapp_amount_bounds ALTER COLUMN amount_lower_bound SET (pg_attver=98245696);
ALTER TABLE ONLY public.zkapp_amount_bounds ALTER COLUMN amount_upper_bound SET (pg_attver=98245696);


ALTER TABLE public.zkapp_amount_bounds OWNER TO postgres;

--
-- Name: zkapp_amount_bounds_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_amount_bounds_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_amount_bounds_id_seq OWNER TO postgres;

--
-- Name: zkapp_amount_bounds_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_amount_bounds_id_seq OWNED BY public.zkapp_amount_bounds.id;


--
-- Name: zkapp_balance_bounds; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_balance_bounds (
    id integer NOT NULL,
    balance_lower_bound text NOT NULL,
    balance_upper_bound text NOT NULL
);
ALTER TABLE ONLY public.zkapp_balance_bounds ALTER COLUMN id SET (pg_attver=98058440);
ALTER TABLE ONLY public.zkapp_balance_bounds ALTER COLUMN balance_lower_bound SET (pg_attver=98058440);
ALTER TABLE ONLY public.zkapp_balance_bounds ALTER COLUMN balance_upper_bound SET (pg_attver=98058440);


ALTER TABLE public.zkapp_balance_bounds OWNER TO postgres;

--
-- Name: zkapp_balance_bounds_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_balance_bounds_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_balance_bounds_id_seq OWNER TO postgres;

--
-- Name: zkapp_balance_bounds_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_balance_bounds_id_seq OWNED BY public.zkapp_balance_bounds.id;


--
-- Name: zkapp_commands; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_commands (
    id integer NOT NULL,
    zkapp_fee_payer_body_id integer NOT NULL,
    zkapp_account_updates_ids integer[] NOT NULL,
    memo text NOT NULL,
    hash text NOT NULL
);
ALTER TABLE ONLY public.zkapp_commands ALTER COLUMN id SET (pg_attver=98528464);
ALTER TABLE ONLY public.zkapp_commands ALTER COLUMN zkapp_fee_payer_body_id SET (pg_attver=98528464);
ALTER TABLE ONLY public.zkapp_commands ALTER COLUMN zkapp_account_updates_ids SET (pg_attver=98528464);
ALTER TABLE ONLY public.zkapp_commands ALTER COLUMN memo SET (pg_attver=98528464);
ALTER TABLE ONLY public.zkapp_commands ALTER COLUMN hash SET (pg_attver=98528464);


ALTER TABLE public.zkapp_commands OWNER TO postgres;

--
-- Name: zkapp_commands_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_commands_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_commands_id_seq OWNER TO postgres;

--
-- Name: zkapp_commands_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_commands_id_seq OWNED BY public.zkapp_commands.id;


--
-- Name: zkapp_epoch_data; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_epoch_data (
    id integer NOT NULL,
    epoch_ledger_id integer,
    epoch_seed text,
    start_checkpoint text,
    lock_checkpoint text,
    epoch_length_id integer
);
ALTER TABLE ONLY public.zkapp_epoch_data ALTER COLUMN id SET (pg_attver=98306096);
ALTER TABLE ONLY public.zkapp_epoch_data ALTER COLUMN epoch_ledger_id SET (pg_attver=98306096);
ALTER TABLE ONLY public.zkapp_epoch_data ALTER COLUMN epoch_seed SET (pg_attver=98306096);
ALTER TABLE ONLY public.zkapp_epoch_data ALTER COLUMN start_checkpoint SET (pg_attver=98306096);
ALTER TABLE ONLY public.zkapp_epoch_data ALTER COLUMN lock_checkpoint SET (pg_attver=98306096);
ALTER TABLE ONLY public.zkapp_epoch_data ALTER COLUMN epoch_length_id SET (pg_attver=98306096);


ALTER TABLE public.zkapp_epoch_data OWNER TO postgres;

--
-- Name: zkapp_epoch_data_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_epoch_data_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_epoch_data_id_seq OWNER TO postgres;

--
-- Name: zkapp_epoch_data_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_epoch_data_id_seq OWNED BY public.zkapp_epoch_data.id;


--
-- Name: zkapp_epoch_ledger; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_epoch_ledger (
    id integer NOT NULL,
    hash_id integer,
    total_currency_id integer
);
ALTER TABLE ONLY public.zkapp_epoch_ledger ALTER COLUMN id SET (pg_attver=98279296);
ALTER TABLE ONLY public.zkapp_epoch_ledger ALTER COLUMN hash_id SET (pg_attver=98279296);
ALTER TABLE ONLY public.zkapp_epoch_ledger ALTER COLUMN total_currency_id SET (pg_attver=98279296);


ALTER TABLE public.zkapp_epoch_ledger OWNER TO postgres;

--
-- Name: zkapp_epoch_ledger_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_epoch_ledger_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_epoch_ledger_id_seq OWNER TO postgres;

--
-- Name: zkapp_epoch_ledger_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_epoch_ledger_id_seq OWNED BY public.zkapp_epoch_ledger.id;


--
-- Name: zkapp_events; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_events (
    id integer NOT NULL,
    element_ids integer[] NOT NULL
);
ALTER TABLE ONLY public.zkapp_events ALTER COLUMN id SET (pg_attver=97856384);
ALTER TABLE ONLY public.zkapp_events ALTER COLUMN element_ids SET (pg_attver=97856384);


ALTER TABLE public.zkapp_events OWNER TO postgres;

--
-- Name: zkapp_events_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_events_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_events_id_seq OWNER TO postgres;

--
-- Name: zkapp_events_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_events_id_seq OWNED BY public.zkapp_events.id;


--
-- Name: zkapp_fee_payer_body; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_fee_payer_body (
    id integer NOT NULL,
    public_key_id integer NOT NULL,
    fee text NOT NULL,
    valid_until bigint,
    nonce bigint NOT NULL
);
ALTER TABLE ONLY public.zkapp_fee_payer_body ALTER COLUMN id SET (pg_attver=98384632);
ALTER TABLE ONLY public.zkapp_fee_payer_body ALTER COLUMN public_key_id SET (pg_attver=98384632);
ALTER TABLE ONLY public.zkapp_fee_payer_body ALTER COLUMN fee SET (pg_attver=98384632);
ALTER TABLE ONLY public.zkapp_fee_payer_body ALTER COLUMN valid_until SET (pg_attver=98384632);
ALTER TABLE ONLY public.zkapp_fee_payer_body ALTER COLUMN nonce SET (pg_attver=98384632);


ALTER TABLE public.zkapp_fee_payer_body OWNER TO postgres;

--
-- Name: zkapp_fee_payer_body_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_fee_payer_body_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_fee_payer_body_id_seq OWNER TO postgres;

--
-- Name: zkapp_fee_payer_body_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_fee_payer_body_id_seq OWNED BY public.zkapp_fee_payer_body.id;


--
-- Name: zkapp_field; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_field (
    id integer NOT NULL,
    field text NOT NULL
);
ALTER TABLE ONLY public.zkapp_field ALTER COLUMN id SET (pg_attver=97426640);
ALTER TABLE ONLY public.zkapp_field ALTER COLUMN field SET (pg_attver=97426640);


ALTER TABLE public.zkapp_field OWNER TO postgres;

--
-- Name: zkapp_field_array; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_field_array (
    id integer NOT NULL,
    element_ids integer[] NOT NULL
);
ALTER TABLE ONLY public.zkapp_field_array ALTER COLUMN id SET (pg_attver=97454416);
ALTER TABLE ONLY public.zkapp_field_array ALTER COLUMN element_ids SET (pg_attver=97454416);


ALTER TABLE public.zkapp_field_array OWNER TO postgres;

--
-- Name: zkapp_field_array_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_field_array_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_field_array_id_seq OWNER TO postgres;

--
-- Name: zkapp_field_array_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_field_array_id_seq OWNED BY public.zkapp_field_array.id;


--
-- Name: zkapp_field_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_field_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_field_id_seq OWNER TO postgres;

--
-- Name: zkapp_field_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_field_id_seq OWNED BY public.zkapp_field.id;


--
-- Name: zkapp_global_slot_bounds; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_global_slot_bounds (
    id integer NOT NULL,
    global_slot_lower_bound bigint NOT NULL,
    global_slot_upper_bound bigint NOT NULL
);
ALTER TABLE ONLY public.zkapp_global_slot_bounds ALTER COLUMN id SET (pg_attver=98265760);
ALTER TABLE ONLY public.zkapp_global_slot_bounds ALTER COLUMN global_slot_lower_bound SET (pg_attver=98265760);
ALTER TABLE ONLY public.zkapp_global_slot_bounds ALTER COLUMN global_slot_upper_bound SET (pg_attver=98265760);


ALTER TABLE public.zkapp_global_slot_bounds OWNER TO postgres;

--
-- Name: zkapp_global_slot_bounds_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_global_slot_bounds_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_global_slot_bounds_id_seq OWNER TO postgres;

--
-- Name: zkapp_global_slot_bounds_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_global_slot_bounds_id_seq OWNED BY public.zkapp_global_slot_bounds.id;


--
-- Name: zkapp_length_bounds; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_length_bounds (
    id integer NOT NULL,
    length_lower_bound bigint NOT NULL,
    length_upper_bound bigint NOT NULL
);
ALTER TABLE ONLY public.zkapp_length_bounds ALTER COLUMN id SET (pg_attver=98232184);
ALTER TABLE ONLY public.zkapp_length_bounds ALTER COLUMN length_lower_bound SET (pg_attver=98232184);
ALTER TABLE ONLY public.zkapp_length_bounds ALTER COLUMN length_upper_bound SET (pg_attver=98232184);


ALTER TABLE public.zkapp_length_bounds OWNER TO postgres;

--
-- Name: zkapp_length_bounds_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_length_bounds_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_length_bounds_id_seq OWNER TO postgres;

--
-- Name: zkapp_length_bounds_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_length_bounds_id_seq OWNED BY public.zkapp_length_bounds.id;


--
-- Name: zkapp_network_precondition; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_network_precondition (
    id integer NOT NULL,
    snarked_ledger_hash_id integer,
    blockchain_length_id integer,
    min_window_density_id integer,
    total_currency_id integer,
    global_slot_since_genesis integer,
    staking_epoch_data_id integer,
    next_epoch_data_id integer
);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN id SET (pg_attver=98337448);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN snarked_ledger_hash_id SET (pg_attver=98337448);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN blockchain_length_id SET (pg_attver=98337448);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN min_window_density_id SET (pg_attver=98337448);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN total_currency_id SET (pg_attver=98337448);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN global_slot_since_genesis SET (pg_attver=98337448);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN staking_epoch_data_id SET (pg_attver=98337448);
ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN next_epoch_data_id SET (pg_attver=98337448);


ALTER TABLE public.zkapp_network_precondition OWNER TO postgres;

--
-- Name: zkapp_network_precondition_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_network_precondition_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_network_precondition_id_seq OWNER TO postgres;

--
-- Name: zkapp_network_precondition_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_network_precondition_id_seq OWNED BY public.zkapp_network_precondition.id;


--
-- Name: zkapp_nonce_bounds; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_nonce_bounds (
    id integer NOT NULL,
    nonce_lower_bound bigint NOT NULL,
    nonce_upper_bound bigint NOT NULL
);
ALTER TABLE ONLY public.zkapp_nonce_bounds ALTER COLUMN id SET (pg_attver=98079632);
ALTER TABLE ONLY public.zkapp_nonce_bounds ALTER COLUMN nonce_lower_bound SET (pg_attver=98079632);
ALTER TABLE ONLY public.zkapp_nonce_bounds ALTER COLUMN nonce_upper_bound SET (pg_attver=98079632);


ALTER TABLE public.zkapp_nonce_bounds OWNER TO postgres;

--
-- Name: zkapp_nonce_bounds_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_nonce_bounds_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_nonce_bounds_id_seq OWNER TO postgres;

--
-- Name: zkapp_nonce_bounds_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_nonce_bounds_id_seq OWNED BY public.zkapp_nonce_bounds.id;


--
-- Name: zkapp_permissions; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_permissions (
    id integer NOT NULL,
    edit_state public.zkapp_auth_required_type NOT NULL,
    send public.zkapp_auth_required_type NOT NULL,
    receive public.zkapp_auth_required_type NOT NULL,
    access public.zkapp_auth_required_type NOT NULL,
    set_delegate public.zkapp_auth_required_type NOT NULL,
    set_permissions public.zkapp_auth_required_type NOT NULL,
    set_verification_key_auth public.zkapp_auth_required_type NOT NULL,
    set_verification_key_txn_version integer NOT NULL,
    set_zkapp_uri public.zkapp_auth_required_type NOT NULL,
    edit_action_state public.zkapp_auth_required_type NOT NULL,
    set_token_symbol public.zkapp_auth_required_type NOT NULL,
    increment_nonce public.zkapp_auth_required_type NOT NULL,
    set_voting_for public.zkapp_auth_required_type NOT NULL,
    set_timing public.zkapp_auth_required_type NOT NULL
);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN id SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN edit_state SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN send SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN receive SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN access SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_delegate SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_permissions SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_verification_key_auth SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_verification_key_txn_version SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_zkapp_uri SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN edit_action_state SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_token_symbol SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN increment_nonce SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_voting_for SET (pg_attver=97931992);
ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN set_timing SET (pg_attver=97931992);


ALTER TABLE public.zkapp_permissions OWNER TO postgres;

--
-- Name: zkapp_permissions_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_permissions_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_permissions_id_seq OWNER TO postgres;

--
-- Name: zkapp_permissions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_permissions_id_seq OWNED BY public.zkapp_permissions.id;


--
-- Name: zkapp_states; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_states (
    id integer NOT NULL,
    element0 integer NOT NULL,
    element1 integer NOT NULL,
    element2 integer NOT NULL,
    element3 integer NOT NULL,
    element4 integer NOT NULL,
    element5 integer NOT NULL,
    element6 integer NOT NULL,
    element7 integer NOT NULL,
    element8 integer NOT NULL,
    element9 integer NOT NULL,
    element10 integer NOT NULL,
    element11 integer NOT NULL,
    element12 integer NOT NULL,
    element13 integer NOT NULL,
    element14 integer NOT NULL,
    element15 integer NOT NULL,
    element16 integer NOT NULL,
    element17 integer NOT NULL,
    element18 integer NOT NULL,
    element19 integer NOT NULL,
    element20 integer NOT NULL,
    element21 integer NOT NULL,
    element22 integer NOT NULL,
    element23 integer NOT NULL,
    element24 integer NOT NULL,
    element25 integer NOT NULL,
    element26 integer NOT NULL,
    element27 integer NOT NULL,
    element28 integer NOT NULL,
    element29 integer NOT NULL,
    element30 integer NOT NULL,
    element31 integer NOT NULL
);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN id SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element0 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element1 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element2 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element3 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element4 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element5 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element6 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element7 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element8 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element9 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element10 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element11 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element12 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element13 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element14 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element15 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element16 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element17 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element18 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element19 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element20 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element21 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element22 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element23 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element24 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element25 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element26 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element27 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element28 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element29 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element30 SET (pg_attver=97642536);
ALTER TABLE ONLY public.zkapp_states ALTER COLUMN element31 SET (pg_attver=97642536);


ALTER TABLE public.zkapp_states OWNER TO postgres;

--
-- Name: zkapp_states_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_states_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_states_id_seq OWNER TO postgres;

--
-- Name: zkapp_states_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_states_id_seq OWNED BY public.zkapp_states.id;


--
-- Name: zkapp_states_nullable; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_states_nullable (
    id integer NOT NULL,
    element0 integer,
    element1 integer,
    element2 integer,
    element3 integer,
    element4 integer,
    element5 integer,
    element6 integer,
    element7 integer,
    element8 integer,
    element9 integer,
    element10 integer,
    element11 integer,
    element12 integer,
    element13 integer,
    element14 integer,
    element15 integer,
    element16 integer,
    element17 integer,
    element18 integer,
    element19 integer,
    element20 integer,
    element21 integer,
    element22 integer,
    element23 integer,
    element24 integer,
    element25 integer,
    element26 integer,
    element27 integer,
    element28 integer,
    element29 integer,
    element30 integer,
    element31 integer
);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN id SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element0 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element1 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element2 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element3 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element4 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element5 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element6 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element7 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element8 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element9 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element10 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element11 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element12 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element13 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element14 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element15 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element16 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element17 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element18 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element19 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element20 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element21 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element22 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element23 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element24 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element25 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element26 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element27 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element28 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element29 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element30 SET (pg_attver=97474312);
ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN element31 SET (pg_attver=97474312);


ALTER TABLE public.zkapp_states_nullable OWNER TO postgres;

--
-- Name: zkapp_states_nullable_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_states_nullable_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_states_nullable_id_seq OWNER TO postgres;

--
-- Name: zkapp_states_nullable_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_states_nullable_id_seq OWNED BY public.zkapp_states_nullable.id;


--
-- Name: zkapp_timing_info; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_timing_info (
    id integer NOT NULL,
    initial_minimum_balance text NOT NULL,
    cliff_time bigint NOT NULL,
    cliff_amount text NOT NULL,
    vesting_period bigint NOT NULL,
    vesting_increment text NOT NULL
);
ALTER TABLE ONLY public.zkapp_timing_info ALTER COLUMN id SET (pg_attver=97953144);
ALTER TABLE ONLY public.zkapp_timing_info ALTER COLUMN initial_minimum_balance SET (pg_attver=97953144);
ALTER TABLE ONLY public.zkapp_timing_info ALTER COLUMN cliff_time SET (pg_attver=97953144);
ALTER TABLE ONLY public.zkapp_timing_info ALTER COLUMN cliff_amount SET (pg_attver=97953144);
ALTER TABLE ONLY public.zkapp_timing_info ALTER COLUMN vesting_period SET (pg_attver=97953144);
ALTER TABLE ONLY public.zkapp_timing_info ALTER COLUMN vesting_increment SET (pg_attver=97953144);


ALTER TABLE public.zkapp_timing_info OWNER TO postgres;

--
-- Name: zkapp_timing_info_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_timing_info_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_timing_info_id_seq OWNER TO postgres;

--
-- Name: zkapp_timing_info_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_timing_info_id_seq OWNED BY public.zkapp_timing_info.id;


--
-- Name: zkapp_token_id_bounds; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_token_id_bounds (
    id integer NOT NULL,
    token_id_lower_bound text NOT NULL,
    token_id_upper_bound text NOT NULL
);
ALTER TABLE ONLY public.zkapp_token_id_bounds ALTER COLUMN id SET (pg_attver=98208304);
ALTER TABLE ONLY public.zkapp_token_id_bounds ALTER COLUMN token_id_lower_bound SET (pg_attver=98208304);
ALTER TABLE ONLY public.zkapp_token_id_bounds ALTER COLUMN token_id_upper_bound SET (pg_attver=98208304);


ALTER TABLE public.zkapp_token_id_bounds OWNER TO postgres;

--
-- Name: zkapp_token_id_bounds_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_token_id_bounds_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_token_id_bounds_id_seq OWNER TO postgres;

--
-- Name: zkapp_token_id_bounds_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_token_id_bounds_id_seq OWNED BY public.zkapp_token_id_bounds.id;


--
-- Name: zkapp_updates; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_updates (
    id integer NOT NULL,
    app_state_id integer NOT NULL,
    delegate_id integer,
    verification_key_id integer,
    permissions_id integer,
    zkapp_uri_id integer,
    token_symbol_id integer,
    timing_id integer,
    voting_for_id integer
);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN app_state_id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN delegate_id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN verification_key_id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN permissions_id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN zkapp_uri_id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN token_symbol_id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN timing_id SET (pg_attver=98000080);
ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN voting_for_id SET (pg_attver=98000080);


ALTER TABLE public.zkapp_updates OWNER TO postgres;

--
-- Name: zkapp_updates_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_updates_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_updates_id_seq OWNER TO postgres;

--
-- Name: zkapp_updates_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_updates_id_seq OWNED BY public.zkapp_updates.id;


--
-- Name: zkapp_uris; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_uris (
    id integer NOT NULL,
    value bytea NOT NULL
);
ALTER TABLE ONLY public.zkapp_uris ALTER COLUMN id SET (pg_attver=97974176);
ALTER TABLE ONLY public.zkapp_uris ALTER COLUMN value SET (pg_attver=97974176);


ALTER TABLE public.zkapp_uris OWNER TO postgres;

--
-- Name: zkapp_uris_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_uris_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_uris_id_seq OWNER TO postgres;

--
-- Name: zkapp_uris_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_uris_id_seq OWNED BY public.zkapp_uris.id;


--
-- Name: zkapp_verification_key_hashes; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_verification_key_hashes (
    id integer NOT NULL,
    value text NOT NULL
);
ALTER TABLE ONLY public.zkapp_verification_key_hashes ALTER COLUMN id SET (pg_attver=97875952);
ALTER TABLE ONLY public.zkapp_verification_key_hashes ALTER COLUMN value SET (pg_attver=97875952);


ALTER TABLE public.zkapp_verification_key_hashes OWNER TO postgres;

--
-- Name: zkapp_verification_key_hashes_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_verification_key_hashes_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_verification_key_hashes_id_seq OWNER TO postgres;

--
-- Name: zkapp_verification_key_hashes_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_verification_key_hashes_id_seq OWNED BY public.zkapp_verification_key_hashes.id;


--
-- Name: zkapp_verification_keys; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zkapp_verification_keys (
    id integer NOT NULL,
    verification_key text NOT NULL,
    hash_id integer NOT NULL
);
ALTER TABLE ONLY public.zkapp_verification_keys ALTER COLUMN id SET (pg_attver=97898456);
ALTER TABLE ONLY public.zkapp_verification_keys ALTER COLUMN verification_key SET (pg_attver=97898456);
ALTER TABLE ONLY public.zkapp_verification_keys ALTER COLUMN hash_id SET (pg_attver=97898456);


ALTER TABLE public.zkapp_verification_keys OWNER TO postgres;

--
-- Name: zkapp_verification_keys_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.zkapp_verification_keys_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER TABLE public.zkapp_verification_keys_id_seq OWNER TO postgres;

--
-- Name: zkapp_verification_keys_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.zkapp_verification_keys_id_seq OWNED BY public.zkapp_verification_keys.id;


--
-- Name: account_identifiers id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.account_identifiers ALTER COLUMN id SET DEFAULT nextval('public.account_identifiers_id_seq'::regclass);


--
-- Name: blocks id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks ALTER COLUMN id SET DEFAULT nextval('public.blocks_id_seq'::regclass);


--
-- Name: epoch_data id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.epoch_data ALTER COLUMN id SET DEFAULT nextval('public.epoch_data_id_seq'::regclass);


--
-- Name: internal_commands id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.internal_commands ALTER COLUMN id SET DEFAULT nextval('public.internal_commands_id_seq'::regclass);


--
-- Name: protocol_versions id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.protocol_versions ALTER COLUMN id SET DEFAULT nextval('public.protocol_versions_id_seq'::regclass);


--
-- Name: public_keys id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.public_keys ALTER COLUMN id SET DEFAULT nextval('public.public_keys_id_seq'::regclass);


--
-- Name: snarked_ledger_hashes id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.snarked_ledger_hashes ALTER COLUMN id SET DEFAULT nextval('public.snarked_ledger_hashes_id_seq'::regclass);


--
-- Name: timing_info id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.timing_info ALTER COLUMN id SET DEFAULT nextval('public.timing_info_id_seq'::regclass);


--
-- Name: token_symbols id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.token_symbols ALTER COLUMN id SET DEFAULT nextval('public.token_symbols_id_seq'::regclass);


--
-- Name: tokens id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tokens ALTER COLUMN id SET DEFAULT nextval('public.tokens_id_seq'::regclass);


--
-- Name: user_commands id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_commands ALTER COLUMN id SET DEFAULT nextval('public.user_commands_id_seq'::regclass);


--
-- Name: voting_for id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.voting_for ALTER COLUMN id SET DEFAULT nextval('public.voting_for_id_seq'::regclass);


--
-- Name: zkapp_account_precondition id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition ALTER COLUMN id SET DEFAULT nextval('public.zkapp_account_precondition_id_seq'::regclass);


--
-- Name: zkapp_account_update id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update ALTER COLUMN id SET DEFAULT nextval('public.zkapp_account_update_id_seq'::regclass);


--
-- Name: zkapp_account_update_body id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body ALTER COLUMN id SET DEFAULT nextval('public.zkapp_account_update_body_id_seq'::regclass);


--
-- Name: zkapp_account_update_failures id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_failures ALTER COLUMN id SET DEFAULT nextval('public.zkapp_account_update_failures_id_seq'::regclass);


--
-- Name: zkapp_accounts id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_accounts ALTER COLUMN id SET DEFAULT nextval('public.zkapp_accounts_id_seq'::regclass);


--
-- Name: zkapp_action_states id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_action_states ALTER COLUMN id SET DEFAULT nextval('public.zkapp_action_states_id_seq'::regclass);


--
-- Name: zkapp_amount_bounds id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_amount_bounds ALTER COLUMN id SET DEFAULT nextval('public.zkapp_amount_bounds_id_seq'::regclass);


--
-- Name: zkapp_balance_bounds id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_balance_bounds ALTER COLUMN id SET DEFAULT nextval('public.zkapp_balance_bounds_id_seq'::regclass);


--
-- Name: zkapp_commands id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_commands ALTER COLUMN id SET DEFAULT nextval('public.zkapp_commands_id_seq'::regclass);


--
-- Name: zkapp_epoch_data id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_data ALTER COLUMN id SET DEFAULT nextval('public.zkapp_epoch_data_id_seq'::regclass);


--
-- Name: zkapp_epoch_ledger id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_ledger ALTER COLUMN id SET DEFAULT nextval('public.zkapp_epoch_ledger_id_seq'::regclass);


--
-- Name: zkapp_events id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_events ALTER COLUMN id SET DEFAULT nextval('public.zkapp_events_id_seq'::regclass);


--
-- Name: zkapp_fee_payer_body id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_fee_payer_body ALTER COLUMN id SET DEFAULT nextval('public.zkapp_fee_payer_body_id_seq'::regclass);


--
-- Name: zkapp_field id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_field ALTER COLUMN id SET DEFAULT nextval('public.zkapp_field_id_seq'::regclass);


--
-- Name: zkapp_field_array id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_field_array ALTER COLUMN id SET DEFAULT nextval('public.zkapp_field_array_id_seq'::regclass);


--
-- Name: zkapp_global_slot_bounds id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_global_slot_bounds ALTER COLUMN id SET DEFAULT nextval('public.zkapp_global_slot_bounds_id_seq'::regclass);


--
-- Name: zkapp_length_bounds id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_length_bounds ALTER COLUMN id SET DEFAULT nextval('public.zkapp_length_bounds_id_seq'::regclass);


--
-- Name: zkapp_network_precondition id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition ALTER COLUMN id SET DEFAULT nextval('public.zkapp_network_precondition_id_seq'::regclass);


--
-- Name: zkapp_nonce_bounds id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_nonce_bounds ALTER COLUMN id SET DEFAULT nextval('public.zkapp_nonce_bounds_id_seq'::regclass);


--
-- Name: zkapp_permissions id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_permissions ALTER COLUMN id SET DEFAULT nextval('public.zkapp_permissions_id_seq'::regclass);


--
-- Name: zkapp_states id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states ALTER COLUMN id SET DEFAULT nextval('public.zkapp_states_id_seq'::regclass);


--
-- Name: zkapp_states_nullable id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable ALTER COLUMN id SET DEFAULT nextval('public.zkapp_states_nullable_id_seq'::regclass);


--
-- Name: zkapp_timing_info id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_timing_info ALTER COLUMN id SET DEFAULT nextval('public.zkapp_timing_info_id_seq'::regclass);


--
-- Name: zkapp_token_id_bounds id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_token_id_bounds ALTER COLUMN id SET DEFAULT nextval('public.zkapp_token_id_bounds_id_seq'::regclass);


--
-- Name: zkapp_updates id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates ALTER COLUMN id SET DEFAULT nextval('public.zkapp_updates_id_seq'::regclass);


--
-- Name: zkapp_uris id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_uris ALTER COLUMN id SET DEFAULT nextval('public.zkapp_uris_id_seq'::regclass);


--
-- Name: zkapp_verification_key_hashes id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_key_hashes ALTER COLUMN id SET DEFAULT nextval('public.zkapp_verification_key_hashes_id_seq'::regclass);


--
-- Name: zkapp_verification_keys id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_keys ALTER COLUMN id SET DEFAULT nextval('public.zkapp_verification_keys_id_seq'::regclass);


--
-- Data for Name: account_identifiers; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.account_identifiers (id, public_key_id, token_id) FROM stdin;
1	2	1
2	3	1
3	4	1
4	5	1
5	6	1
6	7	1
7	8	1
8	1	1
9	9	1
\.


--
-- Data for Name: accounts_accessed; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.accounts_accessed (ledger_index, block_id, account_identifier_id, token_symbol_id, balance, nonce, receipt_chain_hash, delegate_id, voting_for_id, timing_id, permissions_id, zkapp_id) FROM stdin;
3	1	1	1	500000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	2	1	1	1	\N
7	1	2	1	499000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	3	1	2	1	\N
5	1	3	1	499000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
1	1	4	1	5000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	5	1	4	1	\N
4	1	5	1	11550000000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	5	1	\N
2	1	6	1	65500000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	2	1	6	1	\N
6	1	7	1	11550000000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	3	1	7	1	\N
0	1	8	1	1000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	1	1	8	1	\N
5	2	3	1	859000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
5	3	3	1	1219000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
5	4	3	1	1579000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
7	5	2	1	859000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	3	1	2	1	\N
5	6	3	1	1939000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
7	7	2	1	498500000000	2	2n1RrzzgsnJ3xC3VT41aAxA39MJPZC47mYCzwk2hq1gNW5ZKSLwn	3	1	2	1	\N
5	7	3	1	2309500000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	7	7	1	11549990000000000	2	2n1om4TXV9U4zcGaaRHAthD6PWVy56uHxM4idNDXQ74cvMA73SvX	3	1	7	1	\N
7	8	2	1	869000000000	2	2n1RrzzgsnJ3xC3VT41aAxA39MJPZC47mYCzwk2hq1gNW5ZKSLwn	3	1	2	1	\N
6	8	7	1	11549990000000000	2	2n1om4TXV9U4zcGaaRHAthD6PWVy56uHxM4idNDXQ74cvMA73SvX	3	1	7	1	\N
7	9	2	1	498000000000	4	2n24ArEhb8RbVuWUV9Aw5hUsuamKR1xFmypjQZVkb19awq5kA3zd	3	1	2	1	\N
5	9	3	1	2690000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	9	7	1	11549970000000000	6	2mzvdFaGusvm4BL82yimojv9Aiq6UfsCZwAFXY6JXpZmJaB4DKik	3	1	7	1	\N
7	10	2	1	878500000000	4	2n24ArEhb8RbVuWUV9Aw5hUsuamKR1xFmypjQZVkb19awq5kA3zd	3	1	2	1	\N
6	10	7	1	11549970000000000	6	2mzvdFaGusvm4BL82yimojv9Aiq6UfsCZwAFXY6JXpZmJaB4DKik	3	1	7	1	\N
7	11	2	1	908000000000	9	2mzaJPw49uEYkNh1oMHpUnV7qrPfkwxLzo6hMGP7KLtB2tcq8c8t	3	1	2	1	\N
6	11	7	1	11549920000000000	16	2n1VcB7apdi8VABsmHjAJckdBWPPso8LX4gLeGSTQLW7kZn8U2k5	3	1	7	1	\N
7	12	2	1	496750000000	9	2mzaJPw49uEYkNh1oMHpUnV7qrPfkwxLzo6hMGP7KLtB2tcq8c8t	3	1	2	1	\N
5	12	3	1	3101250000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	12	7	1	11549920000000000	16	2n1VcB7apdi8VABsmHjAJckdBWPPso8LX4gLeGSTQLW7kZn8U2k5	3	1	7	1	\N
7	13	2	1	876750000000	11	2n1umk1eXsFxt3j8jRd7qXYaSzXhpP64cP4HoQ39THUmgbQ8bM2i	3	1	2	1	\N
6	13	7	1	11549900000000000	20	2mztpAa6gijNT1NeQVzQaHY9hAo55UcULDEMYMprVwCA2WQMMRew	3	1	7	1	\N
7	14	2	1	496250000000	11	2n1umk1eXsFxt3j8jRd7qXYaSzXhpP64cP4HoQ39THUmgbQ8bM2i	3	1	2	1	\N
5	14	3	1	3481750000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	14	7	1	11549900000000000	20	2mztpAa6gijNT1NeQVzQaHY9hAo55UcULDEMYMprVwCA2WQMMRew	3	1	7	1	\N
7	15	2	1	495500000000	14	2n1f9eWF4Hxcdb577nrVdbrdiLV9HUKQiwSb31dJJVSDsUngyfS2	3	1	2	1	\N
5	15	3	1	3872500000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	15	7	1	11549870000000000	26	2n25oGpqFPCMbmkcmWS7125AZxBCYasJJWjfwiP47oydSG8N3Fq8	3	1	7	1	\N
7	16	2	1	880500000000	16	2n2EzG6BA4MLXY4pEq5HizUyxzqXEbJrSwjdwoqbgpZeb6WNKtnR	3	1	2	1	\N
6	16	7	1	11549845000000000	31	2n29FFNkhEzxF89RN7MTqQNdTLzSwjHEmuXFzw6fRJARQDfV3qcC	3	1	7	1	\N
7	17	2	1	1285500000000	21	2mzfGvCqwtGAP2UPo28mp5SQohG4tETmUHWe7jb6Vpe1ZY5cDqWQ	3	1	2	1	\N
6	17	7	1	11549800000000000	40	2n1AG4B4sPdU1d3rhoL1645KE3xDKiWoGEUKnLuVWdsyctYBDUp9	3	1	7	1	\N
7	18	2	1	1282000000000	35	2mzXnDxKdXqpgKfxniJd5EMWPaYR5Ypoq2KLr3F9Ta6nKVqGmDUs	3	1	2	1	\N
5	18	3	1	4296000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	18	7	1	11549740000000000	52	2n1jZjBXMYay7iLuCo3sJW1Xjz8Fdxq3rzppEW4bHECUh7Q84B6C	3	1	7	1	\N
7	19	2	1	1705500000000	35	2mzXnDxKdXqpgKfxniJd5EMWPaYR5Ypoq2KLr3F9Ta6nKVqGmDUs	3	1	2	1	\N
6	19	7	1	11549740000000000	52	2n1jZjBXMYay7iLuCo3sJW1Xjz8Fdxq3rzppEW4bHECUh7Q84B6C	3	1	7	1	\N
7	20	2	1	1705000000000	37	2mzhSZse6ozvXXpLzWANAFSAEAMWdZjMB5KRdwNrzGvwhNFkwpge	3	1	2	1	\N
5	20	3	1	4293000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	20	7	1	11549680000000000	64	2n2MYC3bXGV6itsVjYagEhxuYLL1bHtL8A9Qw7VFCQ31gdqu5GmG	3	1	7	1	\N
7	21	2	1	2125000000000	40	2mzusaMocERoYW8onbYC6fAxQzvJDiMe14Ms4JDP7ETVrq31GXRn	3	1	2	1	\N
6	21	7	1	11549620000000000	76	2mzsDebD62Qpd2NN5NLW6MR66LCJ4otKQyVmSzM9PkxcxsvNNtd1	3	1	7	1	\N
7	22	2	1	1704250000000	40	2mzusaMocERoYW8onbYC6fAxQzvJDiMe14Ms4JDP7ETVrq31GXRn	3	1	2	1	\N
5	22	3	1	4713750000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	22	7	1	11549620000000000	76	2mzsDebD62Qpd2NN5NLW6MR66LCJ4otKQyVmSzM9PkxcxsvNNtd1	3	1	7	1	\N
7	23	2	1	1703750000000	42	2n1pexmF8r8Qh5H5XvCWWPnutJEnY2pRwibVuzXTcwTvwCoTiMEA	3	1	2	1	\N
5	23	3	1	5104250000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	23	7	1	11549590000000000	82	2n1gX6rNaG1Pmebp2PXqrsu7yoGHKm3C71F4ZbefWhFTYbsXgRuw	3	1	7	1	\N
7	24	2	1	1703250000000	44	2n1GJZWzymctyUdBYMK5nGADKZwojL2raNDxNksXWRvUDQ1FVMMk	3	1	2	1	\N
5	24	3	1	5484750000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	24	7	1	11549570000000000	86	2n17NoR7tVNA7qGEKXe2x4Bk1M5y1ZE3SDMhHS5DcBPiSwQoHmc8	3	1	7	1	\N
7	25	2	1	2083750000000	44	2n1GJZWzymctyUdBYMK5nGADKZwojL2raNDxNksXWRvUDQ1FVMMk	3	1	2	1	\N
6	25	7	1	11549570000000000	86	2n17NoR7tVNA7qGEKXe2x4Bk1M5y1ZE3SDMhHS5DcBPiSwQoHmc8	3	1	7	1	\N
7	26	2	1	2083250000000	46	2mzenVx9KMNbsxBCM1Y18DSfup86LWfBdEzxb6wiF3JjaUdF5HWu	3	1	2	1	\N
5	26	3	1	5484750000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	26	7	1	11549550000000000	90	2mzWnGUvK9FVMHZqAXU1fkgbkChPpV5c7r3Gt8TqMJKLJgGEFCsT	3	1	7	1	\N
7	27	2	1	2463250000000	48	2mzhDBbou6Ua7L9fRFTctCDGrhjgC43bcRcki1hoK7vrPBVVYS3i	3	1	2	1	\N
6	27	7	1	11549530000000000	94	2mzqd63u15dhD6uMQZ3pg6pLFErXDdrkWqHKULja9iGXRAAdoq7h	3	1	7	1	\N
7	28	2	1	2843250000000	50	2n1zeQMfQEXXGbaZL1qan1fVPoTDq4wYmXAdVsg5kBbQMpVzwxY9	3	1	2	1	\N
6	28	7	1	11549510000000000	98	2n1JpRvfEmaqhjtPoqcj4WpixiDZDiS8Ee8GPVNfoFZUDjiMXZgB	3	1	7	1	\N
7	29	2	1	2462750000000	50	2n1zeQMfQEXXGbaZL1qan1fVPoTDq4wYmXAdVsg5kBbQMpVzwxY9	3	1	2	1	\N
5	29	3	1	5865250000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	29	7	1	11549510000000000	98	2n1JpRvfEmaqhjtPoqcj4WpixiDZDiS8Ee8GPVNfoFZUDjiMXZgB	3	1	7	1	\N
7	30	2	1	2462250000000	52	2mznPibxCXbKtGbNt2yzwnjETVBuPJSKQnvoCWwNdgtcsm4YLeGX	3	1	2	1	\N
5	30	3	1	6245750000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	30	7	1	11549490000000000	102	2mzuaoi4ddpHAvKResrL9CjoijxRhTVa7U4sTEehSjB6RcBLRHjd	3	1	7	1	\N
7	31	2	1	2842750000000	52	2mznPibxCXbKtGbNt2yzwnjETVBuPJSKQnvoCWwNdgtcsm4YLeGX	3	1	2	1	\N
6	31	7	1	11549490000000000	102	2mzuaoi4ddpHAvKResrL9CjoijxRhTVa7U4sTEehSjB6RcBLRHjd	3	1	7	1	\N
7	32	2	1	3242750000000	56	2n1LQ5if6wiQmMMAsVrBqhGybU49hfGompPgmncHpfikrzNJM6rC	3	1	2	1	\N
6	32	7	1	11549450000000000	110	2mzbT5bWtiPDAiM2xmTQdA3RfrjofrLgnCtiYfN74v9jGQWNkwDt	3	1	7	1	\N
7	33	2	1	3242000000000	59	2n1y874DkXvHJimW6uf3NdFne1ATqFZDZsRXV3oCTqcxFY8akviu	3	1	2	1	\N
5	33	3	1	6256000000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	33	7	1	11549420000000000	116	2n1rHtyMB2bswEXmdFZ9eDCbonduPrRR2apfDxVXph3SRDoMtYCG	3	1	7	1	\N
7	34	2	1	3241500000000	61	2mzszuPJMUYjNdRb53gUu8SAbqWBstVL614ryPHA6Vbgx5VJKkAT	3	1	2	1	\N
5	34	3	1	6636500000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	34	7	1	11549400000000000	120	2n1EyqcrBJbEb6kXEBKW6xcHWizZ1dkaov2xT9XEW9fyiYE41uaP	3	1	7	1	\N
7	35	2	1	3240750000000	64	2mzbHzAiZkgu9oayVqfhatH7EJa4g428BDzbPGifPVo4wTKAdRTA	3	1	2	1	\N
5	35	3	1	7022250000000	0	2mzbV7WevxLuchs2dAMY4vQBS6XttnCUF8Hvks4XNBQ5qiSGGBQe	4	1	3	1	\N
6	35	7	1	11549375000000000	125	2mzbPijQbQoHRQBwbj3nxtX7ik62mFMFiquhQUXaSycjCNGjt5kP	3	1	7	1	\N
\.


--
-- Data for Name: accounts_created; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.accounts_created (block_id, account_identifier_id, creation_fee) FROM stdin;
\.


--
-- Data for Name: blocks; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.blocks (id, state_hash, parent_id, parent_hash, creator_id, block_winner_id, last_vrf_output, snarked_ledger_hash_id, staking_epoch_data_id, next_epoch_data_id, min_window_density, sub_window_densities, total_currency, ledger_hash, height, global_slot_since_hard_fork, global_slot_since_genesis, protocol_version_id, proposed_protocol_version_id, "timestamp", chain_status) FROM stdin;
5	3NKqj9QzZRKZEkohPB9Wp3JxPC6u9NWopeMNxAEAP2vMVjzgdayo	4	3NKDdjh9AedCk96X1y9ZiDE2MTYGz4uUTBL5buHGW9QSeS9pMZ57	3	8	odAIRoxrHLlbDVvdRPeMZab25JJzalEnQnr15yYtMgE=	1	1	6	77	{3,2,7,7,7,7,7,7,7,7,7}	23167003000001000	jx15bRXzzARyLjrtSL34JcM4mv1urMyq4WqJ9GwysPx9sHreCia	5	8	8	1	2	1796300722000	orphaned
8	3NKeCpSK3oY3RjVkQ3d4dw2ALsBnD5PRvdrdwxpU3eruEivtM8pZ	6	3NKv66BP6Fr1UN8jcmNnh96J3MVhs5h8m5pMLvetYbCMAQAUfbEM	3	8	ZrA5oTEdPML5RcSQAOz-NF2CZYng65S6u0uG06SUcgs=	1	1	9	77	{3,3,7,7,7,7,7,7,7,7,7}	23167003000001000	jxUu7PJQQuxK9MYBvETPWsgGNZXRVe2YSyTHV1kMUuHEY1A3Meq	6	9	9	1	2	1796300737000	orphaned
10	3NKhkLkBRo4NuXRAp594PcteHZNdtDu7vronwkwZ54vrQ7mmMjMT	7	3NLQewh8JL2jL1LckA4Xsvgc9NS3FUzuy175LEMGPLrck2dAnskH	3	8	QxcgsE7yKGyjb8oTPGIYQJFM0I2wsryjQS6fDCi8UwY=	1	1	11	77	{3,4,7,7,7,7,7,7,7,7,7}	23167003000001000	jxhNoFYY9fgTJkr7Mr3xUr8sAN2hvhGcR4BYMx26Lf5irxXwPKY	7	10	10	1	2	1796300752000	orphaned
11	3NL6RVK5vtc7GSz8i8cJ6MF8DSaGdmTrHFvVwsmrAEmEf9HVC7B5	9	3NL49gTWTg8NBn2SpWTdx6qjYXYsmTfAnYowJCYgRCFbyFLpZesK	3	8	rL2XDnUhXdzSsdscjWBzUB9mG2rG4vjjBcupYBb4QAQ=	1	1	12	77	{3,5,7,7,7,7,7,7,7,7,7}	23167003000001000	jxz18sPyMawcgMUVC4K4vQiN5ti6ZwyqpDi9G3pPv7KtjUHZtgc	8	12	12	1	2	1796300782000	orphaned
13	3NK2zk3piV2SVJmrx3KFuUr4Qa2foxnZzwzkvk3yuuxssDfuQ4pP	12	3NKRFJeSR8qaMJdMqaGChETNCMFiGfLvgZ9rMpXWypWW1Xd4LKSC	3	8	3GXt-R5oYrvR18Audfha2gUBg3SQwNQYZEVHTQlGEQ8=	1	1	14	77	{3,6,7,7,7,7,7,7,7,7,7}	23167003000001000	jxsx9w1Bozct4xN8dh262MGCi2xg2NdQQK71gCd6XXBa36knFXo	9	13	13	1	2	1796300797000	orphaned
16	3NL3RNfU6Y6QrMRHH7YdWfhoiGFnvnqpWhxgCqaNSTHKQUFbGmUA	15	3NKVYS4KEwnM11ArBqtXcbpar5UY7nhA6H8C86bZGNasi5Teci9T	3	8	i34j2ohlH2TlhC5DRaCwLXqf31OLnHLBWi52c-fZQQc=	1	1	17	77	{3,6,2,7,7,7,7,7,7,7,7}	23167003000001000	jxMgVKN6bUP18AwCG23qZFL5mWXf1hzEW6f6L3rpmRz6zRgWgTX	11	15	15	1	2	1796300827000	canonical
15	3NKVYS4KEwnM11ArBqtXcbpar5UY7nhA6H8C86bZGNasi5Teci9T	14	3NKKLEBKZmqBLzZ5sVsvZL3RwS4GWVFREPmWq4jzQz8EBxAsCWGM	4	6	U0e1QcLUSafYpfu7-jSu0KeACqb3qH3MV7WFk-4dlQw=	1	1	16	77	{3,6,1,7,7,7,7,7,7,7,7}	23167003000001000	jxBxwYCnb7wNmTXVsz4gjsrJuh1SkESEV6rKwo3muCwtWaNbsbS	10	14	14	1	2	1796300812000	canonical
14	3NKKLEBKZmqBLzZ5sVsvZL3RwS4GWVFREPmWq4jzQz8EBxAsCWGM	12	3NKRFJeSR8qaMJdMqaGChETNCMFiGfLvgZ9rMpXWypWW1Xd4LKSC	4	6	1AW8AwHYD3FLFvwKE4DqQzbjCuUwTtSltgFJPH4N3AY=	1	1	15	77	{3,6,7,7,7,7,7,7,7,7,7}	23167003000001000	jxWGTcuZ6Hm91q71AGsiUnH8phmeWjKcs5iDaUGYZBNew4ipaVV	9	13	13	1	2	1796300797000	canonical
12	3NKRFJeSR8qaMJdMqaGChETNCMFiGfLvgZ9rMpXWypWW1Xd4LKSC	9	3NL49gTWTg8NBn2SpWTdx6qjYXYsmTfAnYowJCYgRCFbyFLpZesK	4	6	fkZumGuTyWluafu2VV-IM4wKKjlmWEgzxV_IrcA8iAE=	1	1	13	77	{3,5,7,7,7,7,7,7,7,7,7}	23167003000001000	jwU8hhaC9b562nKPSQqa4EFjxPEtzYxfYdJNMt1jBSMHFvYpexL	8	12	12	1	2	1796300782000	canonical
9	3NL49gTWTg8NBn2SpWTdx6qjYXYsmTfAnYowJCYgRCFbyFLpZesK	7	3NLQewh8JL2jL1LckA4Xsvgc9NS3FUzuy175LEMGPLrck2dAnskH	4	6	pHjVQKmNEA_W_RE_iy-iN61IHxwWl46js6A9dTy80A0=	1	1	10	77	{3,4,7,7,7,7,7,7,7,7,7}	23167003000001000	jxeCGsCPnJjJ9W1RUtfzRKY3TJ9GQxtpVNTNMRc7ud16dtUhg1o	7	10	10	1	2	1796300752000	canonical
7	3NLQewh8JL2jL1LckA4Xsvgc9NS3FUzuy175LEMGPLrck2dAnskH	6	3NKv66BP6Fr1UN8jcmNnh96J3MVhs5h8m5pMLvetYbCMAQAUfbEM	4	6	wwNo99EnVbdPh0piiXw9SojcB8g7EuUHTeVh5DaUpww=	1	1	8	77	{3,3,7,7,7,7,7,7,7,7,7}	23167003000001000	jwF8MvP5BwpcbMh5vLh6ie9HyQZdRRvMwWpkJoNbyvJdUJs1vRS	6	9	9	1	2	1796300737000	canonical
6	3NKv66BP6Fr1UN8jcmNnh96J3MVhs5h8m5pMLvetYbCMAQAUfbEM	4	3NKDdjh9AedCk96X1y9ZiDE2MTYGz4uUTBL5buHGW9QSeS9pMZ57	4	6	nA1j_Zmwi1Or1rYUclUX_9DuDyyw1EWN9GxtRut2bwo=	1	1	7	77	{3,2,7,7,7,7,7,7,7,7,7}	23167003000001000	jwggVmuMkN3bSQx33YkyVgmeVQczsrfpRKqAygKF6sUz8ZBNEMj	5	8	8	1	2	1796300722000	canonical
4	3NKDdjh9AedCk96X1y9ZiDE2MTYGz4uUTBL5buHGW9QSeS9pMZ57	3	3NLLB8jdsrWZr8ZiRsJHjGkgABzMojwp7SPPSWQEZ2iDh93bPRUW	4	6	KpXJ4jfmdsTgZXsFhgiJESkUje2ADj1mHwRXze1ACA4=	1	1	5	77	{3,1,7,7,7,7,7,7,7,7,7}	23167003000001000	jxoakGAd9a9cmMmTVog1Wajt23e68ddAQRYSaEiNzinrSyJf8vB	4	7	7	1	2	1796300707000	canonical
3	3NLLB8jdsrWZr8ZiRsJHjGkgABzMojwp7SPPSWQEZ2iDh93bPRUW	2	3NLmWMMYeojxR3gUyvouiJRMmTM6mjYmCvCBbXo9su38YVyJDZvQ	4	6	hFPZV2g2f5SU3QnB5-Juwfe5bt5vkZcYFppdoiWqnwg=	1	1	4	77	{3,7,7,7,7,7,7,7,7,7,7}	23167003000001000	jxpmZchXypfMAhxGVWa1NwM8HbVs7NczRSC3EdX3hwrVMTvQFee	3	5	5	1	2	1796300677000	canonical
2	3NLmWMMYeojxR3gUyvouiJRMmTM6mjYmCvCBbXo9su38YVyJDZvQ	1	3NKrHjCkRBn5f4QkMdZ6gWf9Rs1piukbzUJ86LPhN9bSrWvV7iF3	4	6	o9beGs14281Q4xsKLQIWY9UXqN0m2RgzNUsXl54NXwU=	1	1	3	77	{2,7,7,7,7,7,7,7,7,7,7}	23167003000001000	jxk2Hfega5qen3p2JTYKxNoRYpu8wVTuFpzxS1YUqizF3jXNSCb	2	4	4	1	2	1796300662000	canonical
1	3NKrHjCkRBn5f4QkMdZ6gWf9Rs1piukbzUJ86LPhN9bSrWvV7iF3	\N	3NL3XjAWeUxbRuPKQzBm9atkFewr2bJ8rypukjx1CqFwFyr7y5Bc	1	1	39cyg4ZmMtnb_aFUIerNAoAJV8qtkfOpq0zFzPspjgM=	1	1	2	77	{1,7,7,7,7,7,7,7,7,7,7}	23167003000001000	jxhUqYbAxknuvpit9snSk6P8xfuTdLd7Tsj6rAbVXhzW6nFBaVY	1	0	0	1	\N	1796300602000	canonical
18	3NKvt8w4tRFM11o1egFaN4zndjuuk32hdovbTbFLNwY1JdfvGSgu	17	3NKjmdiFrXhiJfCKpbzEBdRyAknyrYdAr4tbsVZvuunvGgmwBBgW	4	6	RFleN4bCKlQyCWxiT0c61GTcwZjUP4V463mWrUV18wI=	1	1	19	77	{3,6,3,1,7,7,7,7,7,7,7}	23167003000001000	jx7dRGQTPP7txLQPSYucZtwDh2pEda8D2d1CstGpZff3jyVTsN2	13	22	22	1	2	1796300932000	orphaned
21	3NKzgarhhtRmy1ywv5E4m5MQkRXge1PUvmeB4f2o4hqdqGvbjdRZ	20	3NKqVU5Sa6Ch5DR2qbSQ4EACU4fSSAKbjTd343BsWS4brnZY8zpv	3	8	LpotjLS48RvKy9Q9eR-trCe91Bx_-f7TG06V3Pr3YAM=	1	1	22	77	{3,6,3,3,7,7,7,7,7,7,7}	23167003000001000	jxiZazuzChDxHSe3P5gonKTDKBSs2VyWoKBzrhVuLv1q5otNGoh	15	24	24	1	2	1796300962000	orphaned
24	3NLJFmJdHR6P5mSeSDBvNNsvwL1t2DmaBGxu2LKqoCDvpYYWZidM	23	3NKyC9yDYN9cjN9k3mBCcJnAVBoSiMUHzX81Ew63DyUB1kD17kTX	4	6	6WcqpIiCAW5ufUgB3KSuLCWM_1_C9RFOjJ_Zw_aZywQ=	1	1	25	77	{3,6,3,5,7,7,7,7,7,7,7}	23167003000001000	jwN183HBDJuomZ52ca4daFvPPEoXYBMbSU7zDruwGxoi2V6nmAM	17	26	26	1	2	1796300992000	orphaned
28	3NKqiEaSND1MK9KY4hejrYFoWk3E8nwH1Mp5RETg4CugMqwXkGrF	27	3NL74q2cTRGc6SDAM5qB3Qyie4UEnq1ZgNnAM2rgTX3Uyhsgoyv9	3	8	3F26_Xjvt4hNLmZd341aLxdowVMy6tXcYw22P7s_CwU=	1	1	29	77	{3,6,3,6,2,7,7,7,7,7,7}	23167003000001000	jwpVG5kpPSWMFZQdXRitFhz2BuP9mt4y9kWH8CafsuMz2Q56P7w	20	29	29	1	2	1796301037000	orphaned
30	3NLmFtTxpB5Tx7KfHtfpRHnG38779551SfbLAYRZR5hY7QETkHGp	29	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	4	6	ymHnHhCDB3sTTcpDfzbvfSMUU-rb7tMjsQE9-2-r6wM=	1	1	31	77	{3,6,3,6,3,7,7,7,7,7,7}	23167003000001000	jx6UeZymxqf8hNmwsT22WSZx76sGgDe4u8AK7Qjxx5XeoeYk5BD	21	30	30	1	2	1796301052000	orphaned
32	3NLmDtV6XZtSUxN4eANT95DXvXZgS1AZJrEGgQVK2eYkLRdRguA8	31	3NKEVhFjqJR6hPRQccH9FChfqJd2FzhXv2sUFgJcC2JsK8jfKDja	3	8	sLC0xKNunjmedhjZGVBf0xcBtepwKs07YG_QLq0DOQc=	1	1	33	77	{3,6,3,6,4,7,7,7,7,7,7}	23167003000001000	jxQvQPAqwwCn5zRmgiZmWBwguyqHBUkSMFvfwjubj6itiqmZ4wr	22	32	32	1	2	1796301082000	canonical
31	3NKEVhFjqJR6hPRQccH9FChfqJd2FzhXv2sUFgJcC2JsK8jfKDja	29	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	3	8	kIOjY2nRQ-3zdLcgrpALcmFWuHBLOFUVye--l0CPvAs=	1	1	32	77	{3,6,3,6,3,7,7,7,7,7,7}	23167003000001000	jwfGqMWuRHUnPKs2fjkJQqbcPyokhFaRuHaGiRWFsqhdPrzzGeu	21	30	30	1	2	1796301052000	canonical
29	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	27	3NL74q2cTRGc6SDAM5qB3Qyie4UEnq1ZgNnAM2rgTX3Uyhsgoyv9	4	6	qDcS4g9BrUw3MDapLBob9WTleYxf6e2TQ7s_FKLFPAA=	1	1	30	77	{3,6,3,6,2,7,7,7,7,7,7}	23167003000001000	jxidvhUrWqhC8D9DKjaiBGXcccVjRRoKY56iaW7dB6JZNkTJEZv	20	29	29	1	2	1796301037000	canonical
27	3NL74q2cTRGc6SDAM5qB3Qyie4UEnq1ZgNnAM2rgTX3Uyhsgoyv9	26	3NLkUz7PEs51843wRBWSDNLHNp7HKWo2KNim7ZVym6qRz5xA83oF	3	8	YE1zwL6I3GBYR6wO8JkKHTLkvrIRXDzzqrbi-dbuKAA=	1	1	28	77	{3,6,3,6,1,7,7,7,7,7,7}	23167003000001000	jxZavPGZfcbSZSVbdK7xUZpsoWj1EEaKvdTBQBhT1AE6Tarywd7	19	28	28	1	2	1796301022000	canonical
26	3NLkUz7PEs51843wRBWSDNLHNp7HKWo2KNim7ZVym6qRz5xA83oF	25	3NKK3ZNxtJx9cpdF2R8h843piGsYUoMPd2mvocHhN48JPn7pL821	4	6	CjXOrS4atmhYJJk_3vrhMSJTgyQ7W1IWJ4nxZSwNUg0=	1	1	27	77	{3,6,3,6,7,7,7,7,7,7,7}	23167003000001000	jxRhVnZygb8CVgo39NTDkDxHEGR2qw11nCmxrzyNgTSySNLjUh2	18	27	27	1	2	1796301007000	canonical
25	3NKK3ZNxtJx9cpdF2R8h843piGsYUoMPd2mvocHhN48JPn7pL821	23	3NKyC9yDYN9cjN9k3mBCcJnAVBoSiMUHzX81Ew63DyUB1kD17kTX	3	8	ygLFh-mgbXqFbGmaDIQkuz0N1R_H5ttLGufUF0BtUQs=	1	1	26	77	{3,6,3,5,7,7,7,7,7,7,7}	23167003000001000	jxD7Yx8zCqcZmZq76BQqosYkMoNAKsTpMdBgQBeEQYQnjmFrubN	17	26	26	1	2	1796300992000	canonical
23	3NKyC9yDYN9cjN9k3mBCcJnAVBoSiMUHzX81Ew63DyUB1kD17kTX	22	3NLDo2wEB9y6nvFr4m3rxr2Rb3GvG9EdWLFzVH2BJBTjxUTjmTS8	4	6	nAmbudiNDkapRvNpHe4akohg-AcPoga_A679kPwRyAk=	1	1	24	77	{3,6,3,4,7,7,7,7,7,7,7}	23167003000001000	jwAFtLgZtieCxqvCuN6qLgPMDcTnGjZvs7PyCZrmQWA1vazQ2Ha	16	25	25	1	2	1796300977000	canonical
22	3NLDo2wEB9y6nvFr4m3rxr2Rb3GvG9EdWLFzVH2BJBTjxUTjmTS8	20	3NKqVU5Sa6Ch5DR2qbSQ4EACU4fSSAKbjTd343BsWS4brnZY8zpv	4	6	G-lWiUZXKn1Jeu1hYv3Z_1h14yggUl-DuTDlLyxWzgw=	1	1	23	77	{3,6,3,3,7,7,7,7,7,7,7}	23167003000001000	jxCscopqLLfachdRWudneSc7DdvCQDA3yJfSDt4mrT18WH13kdk	15	24	24	1	2	1796300962000	canonical
20	3NKqVU5Sa6Ch5DR2qbSQ4EACU4fSSAKbjTd343BsWS4brnZY8zpv	19	3NKjnY3kqfw3RCPM896DVt6hbR4ydiZyDG7Chx5DvQqCeSPnagLn	4	6	SZqwWsUNbdk427olOBWMdn41LQ2kx4NVnxrhWZV2tAY=	1	1	21	77	{3,6,3,2,7,7,7,7,7,7,7}	23167003000001000	jxuv2qxHgQQkRgrQmP9wb7yAjNZT5nYtNPhpSJzQTMojfcCEP5q	14	23	23	1	2	1796300947000	canonical
19	3NKjnY3kqfw3RCPM896DVt6hbR4ydiZyDG7Chx5DvQqCeSPnagLn	17	3NKjmdiFrXhiJfCKpbzEBdRyAknyrYdAr4tbsVZvuunvGgmwBBgW	3	8	ois25odvQC_3KvenR3hDveEGI2ZmP9hxZsaFzvh_uw0=	1	1	20	77	{3,6,3,1,7,7,7,7,7,7,7}	23167003000001000	jy2iPfCD8Anjf3aG9v3trs2VnTYXvnrcRmaWCyzwg5fswkeiNLF	13	22	22	1	2	1796300932000	canonical
17	3NKjmdiFrXhiJfCKpbzEBdRyAknyrYdAr4tbsVZvuunvGgmwBBgW	16	3NL3RNfU6Y6QrMRHH7YdWfhoiGFnvnqpWhxgCqaNSTHKQUFbGmUA	3	8	N1gBh-u561WS8RVMkl32lwK04TUWuvjzewG9bQ9jcQc=	1	1	18	77	{3,6,3,7,7,7,7,7,7,7,7}	23167003000001000	jwW6SQ5ax4vrf6Pqhoj9RsvHyfDFagPZ9Wg4tTRMddd75TFUcbR	12	17	17	1	2	1796300857000	canonical
34	3NKaRtYVkYgkZJEiw8qVJ2Yh42VFTpUd64DGDLgm5evXomqqn7Rz	33	3NKA8B8UNnxdqDZ1LffLZPUsgwXTnkEQZ8TLF9tRn9ts5piANNy3	4	6	ZoDrywxNcK6rDjEDsWxBOywjaMOfqqMPV2RZ5aC4tAk=	1	1	35	77	{3,6,3,6,6,7,7,7,7,7,7}	23167003000001000	jwbqrFDeYV4pKHEqmgveM9e55kQB4482QyRKmBP5MSJegooeXMX	24	34	34	1	2	1796301112000	orphaned
35	3NLHZ2MrzEswq5AGyQnWsdJFL4wTcHNMLXGEA9ncqXd7sQiVnr62	34	3NKaRtYVkYgkZJEiw8qVJ2Yh42VFTpUd64DGDLgm5evXomqqn7Rz	4	6	2Sd6kaF9RVghtQbTazq90b6T_Ttu9Gkvlb00rcDtSw8=	1	1	36	77	{3,6,3,6,6,1,7,7,7,7,7}	23167003000001000	jwrSXssFuz89qVkGJnDxeAjB7579R8Y1ERZz1joX2ymxSzC45Cx	25	35	35	1	2	1796301127000	canonical
33	3NKA8B8UNnxdqDZ1LffLZPUsgwXTnkEQZ8TLF9tRn9ts5piANNy3	32	3NLmDtV6XZtSUxN4eANT95DXvXZgS1AZJrEGgQVK2eYkLRdRguA8	4	6	HzTvsWpP2VLNDuYYV0eJJjkRkXRW-NODEBze2TybWg8=	1	1	34	77	{3,6,3,6,5,7,7,7,7,7,7}	23167003000001000	jwAyj2qQswYWrj99HxfkrdMqa6MXRJ7zrycudbk3qUKi9hTm211	23	33	33	1	2	1796301097000	canonical
\.


--
-- Data for Name: blocks_internal_commands; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.blocks_internal_commands (block_id, internal_command_id, sequence_no, secondary_sequence_no, status, failure_reason) FROM stdin;
2	1	0	0	applied	\N
3	1	0	0	applied	\N
4	1	0	0	applied	\N
5	2	0	0	applied	\N
6	1	0	0	applied	\N
7	1	4	0	applied	\N
7	3	5	0	applied	\N
8	2	4	0	applied	\N
8	4	5	0	applied	\N
9	1	6	0	applied	\N
9	5	7	0	applied	\N
10	2	6	0	applied	\N
10	6	7	0	applied	\N
11	2	15	0	applied	\N
11	7	16	0	applied	\N
12	1	15	0	applied	\N
12	8	16	0	applied	\N
13	2	6	0	applied	\N
13	6	7	0	applied	\N
14	1	6	0	applied	\N
14	5	7	0	applied	\N
15	1	9	0	applied	\N
15	9	10	0	applied	\N
16	2	7	0	applied	\N
16	10	8	0	applied	\N
17	2	14	0	applied	\N
17	11	15	0	applied	\N
18	1	26	0	applied	\N
18	12	27	0	applied	\N
19	2	26	0	applied	\N
19	13	27	0	applied	\N
20	1	14	0	applied	\N
20	14	15	0	applied	\N
21	15	4	0	applied	\N
21	2	16	0	applied	\N
21	16	17	0	applied	\N
22	17	4	0	applied	\N
22	1	16	0	applied	\N
22	18	17	0	applied	\N
23	1	8	0	applied	\N
23	19	9	0	applied	\N
24	1	6	0	applied	\N
24	5	7	0	applied	\N
25	2	6	0	applied	\N
25	6	7	0	applied	\N
26	1	6	0	applied	\N
26	5	7	0	applied	\N
27	2	6	0	applied	\N
27	6	7	0	applied	\N
28	2	6	0	applied	\N
28	6	7	0	applied	\N
29	1	6	0	applied	\N
29	5	7	0	applied	\N
30	1	6	0	applied	\N
30	5	7	0	applied	\N
31	2	6	0	applied	\N
31	6	7	0	applied	\N
32	2	12	0	applied	\N
32	20	13	0	applied	\N
33	1	9	0	applied	\N
33	9	10	0	applied	\N
34	1	6	0	applied	\N
34	5	7	0	applied	\N
35	1	8	0	applied	\N
35	21	9	0	applied	\N
\.


--
-- Data for Name: blocks_user_commands; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.blocks_user_commands (block_id, user_command_id, sequence_no, status, failure_reason) FROM stdin;
7	1	2	applied	\N
7	2	3	applied	\N
8	1	2	applied	\N
8	2	3	applied	\N
9	3	4	applied	\N
9	4	5	applied	\N
10	3	4	applied	\N
10	4	5	applied	\N
11	5	10	applied	\N
11	6	11	applied	\N
11	7	12	applied	\N
11	8	13	applied	\N
11	9	14	applied	\N
12	5	10	applied	\N
12	6	11	applied	\N
12	7	12	applied	\N
12	8	13	applied	\N
12	9	14	applied	\N
13	10	4	applied	\N
13	11	5	applied	\N
14	10	4	applied	\N
14	11	5	applied	\N
15	12	6	applied	\N
15	13	7	applied	\N
15	14	8	applied	\N
16	15	5	applied	\N
16	16	6	applied	\N
17	17	9	applied	\N
17	18	10	applied	\N
17	19	11	applied	\N
17	20	12	applied	\N
17	21	13	applied	\N
18	22	12	applied	\N
18	23	13	applied	\N
18	24	14	applied	\N
18	25	15	applied	\N
18	26	16	applied	\N
18	27	17	applied	\N
18	28	18	applied	\N
18	29	19	applied	\N
18	30	20	applied	\N
18	31	21	applied	\N
18	32	22	applied	\N
18	33	23	applied	\N
18	34	24	applied	\N
18	35	25	applied	\N
19	22	12	applied	\N
19	23	13	applied	\N
19	24	14	applied	\N
19	25	15	applied	\N
19	26	16	applied	\N
19	27	17	applied	\N
19	28	18	applied	\N
19	29	19	applied	\N
19	30	20	applied	\N
19	31	21	applied	\N
19	32	22	applied	\N
19	33	23	applied	\N
19	34	24	applied	\N
19	35	25	applied	\N
20	36	12	applied	\N
20	37	13	applied	\N
21	38	13	applied	\N
21	39	14	applied	\N
21	40	15	applied	\N
22	38	13	applied	\N
22	39	14	applied	\N
22	40	15	applied	\N
23	41	6	applied	\N
23	42	7	applied	\N
24	43	4	applied	\N
24	44	5	applied	\N
25	43	4	applied	\N
25	44	5	applied	\N
26	45	4	applied	\N
26	46	5	applied	\N
27	47	4	applied	\N
27	48	5	applied	\N
28	49	4	applied	\N
28	50	5	applied	\N
29	49	4	applied	\N
29	50	5	applied	\N
30	51	4	applied	\N
30	52	5	applied	\N
31	51	4	applied	\N
31	52	5	applied	\N
32	53	8	applied	\N
32	54	9	applied	\N
32	55	10	applied	\N
32	56	11	applied	\N
33	57	6	applied	\N
33	58	7	applied	\N
33	59	8	applied	\N
34	60	4	applied	\N
34	61	5	applied	\N
35	62	5	applied	\N
35	63	6	applied	\N
35	64	7	applied	\N
\.


--
-- Data for Name: blocks_zkapp_commands; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.blocks_zkapp_commands (block_id, zkapp_command_id, sequence_no, status, failure_reasons_ids) FROM stdin;
7	1	0	failed	{1,2}
7	2	1	failed	{3,2}
8	1	0	failed	{1,2}
8	2	1	failed	{3,2}
9	3	0	failed	{4}
9	4	1	failed	{3,2}
9	5	2	failed	{4}
9	6	3	failed	{3,2}
10	3	0	failed	{4}
10	4	1	failed	{3,2}
10	5	2	failed	{4}
10	6	3	failed	{3,2}
11	7	0	failed	{4}
11	8	1	failed	{3,2}
11	9	2	failed	{4}
11	10	3	failed	{3,2}
11	11	4	failed	{4}
11	12	5	failed	{3,2}
11	13	6	failed	{4}
11	14	7	failed	{3,2}
11	15	8	failed	{4}
11	16	9	failed	{3,2}
12	7	0	failed	{4}
12	8	1	failed	{3,2}
12	9	2	failed	{4}
12	10	3	failed	{3,2}
12	11	4	failed	{4}
12	12	5	failed	{3,2}
12	13	6	failed	{4}
12	14	7	failed	{3,2}
12	15	8	failed	{4}
12	16	9	failed	{3,2}
13	17	0	failed	{4}
13	18	1	failed	{3,2}
13	19	2	failed	{4}
13	20	3	failed	{3,2}
14	17	0	failed	{4}
14	18	1	failed	{3,2}
14	19	2	failed	{4}
14	20	3	failed	{3,2}
15	21	0	failed	{4}
15	22	1	failed	{3,2}
15	23	2	failed	{4}
15	24	3	failed	{3,2}
15	25	4	failed	{4}
15	26	5	failed	{3,2}
16	27	0	failed	{4}
16	28	1	failed	{3,2}
16	29	2	failed	{4}
16	30	3	failed	{3,2}
16	31	4	failed	{4}
17	32	0	failed	{3,2}
17	33	1	failed	{4}
17	34	2	failed	{3,2}
17	35	3	failed	{4}
17	36	4	failed	{3,2}
17	37	5	failed	{4}
17	38	6	failed	{3,2}
17	39	7	failed	{4}
17	40	8	failed	{3,2}
18	41	0	failed	{4}
18	42	1	failed	{3,2}
18	43	2	failed	{4}
18	44	3	failed	{3,2}
18	45	4	failed	{4}
18	46	5	failed	{3,2}
18	47	6	failed	{4}
18	48	7	failed	{3,2}
18	49	8	failed	{4}
18	50	9	failed	{3,2}
18	51	10	failed	{4}
18	52	11	failed	{3,2}
19	41	0	failed	{4}
19	42	1	failed	{3,2}
19	43	2	failed	{4}
19	44	3	failed	{3,2}
19	45	4	failed	{4}
19	46	5	failed	{3,2}
19	47	6	failed	{4}
19	48	7	failed	{3,2}
19	49	8	failed	{4}
19	50	9	failed	{3,2}
19	51	10	failed	{4}
19	52	11	failed	{3,2}
20	53	0	failed	{4}
20	54	1	failed	{3,2}
20	55	2	failed	{4}
20	56	3	failed	{3,2}
20	57	4	failed	{4}
20	58	5	failed	{3,2}
20	59	6	failed	{4}
20	60	7	failed	{3,2}
20	61	8	failed	{4}
20	62	9	failed	{3,2}
20	63	10	failed	{4}
20	64	11	failed	{3,2}
21	65	0	failed	{4}
21	66	1	failed	{3,2}
21	67	2	failed	{4}
21	68	3	failed	{3,2}
21	69	5	failed	{4}
21	70	6	failed	{3,2}
21	71	7	failed	{4}
21	72	8	failed	{3,2}
21	73	9	failed	{4}
21	74	10	failed	{3,2}
21	75	11	failed	{4}
21	76	12	failed	{3,2}
22	65	0	failed	{4}
22	66	1	failed	{3,2}
22	67	2	failed	{4}
22	68	3	failed	{3,2}
22	69	5	failed	{4}
22	70	6	failed	{3,2}
22	71	7	failed	{4}
22	72	8	failed	{3,2}
22	73	9	failed	{4}
22	74	10	failed	{3,2}
22	75	11	failed	{4}
22	76	12	failed	{3,2}
23	77	0	failed	{4}
23	78	1	failed	{3,2}
23	79	2	failed	{4}
23	80	3	failed	{3,2}
23	81	4	failed	{4}
23	82	5	failed	{3,2}
24	83	0	failed	{4}
24	84	1	failed	{3,2}
24	85	2	failed	{4}
24	86	3	failed	{3,2}
25	83	0	failed	{4}
25	84	1	failed	{3,2}
25	85	2	failed	{4}
25	86	3	failed	{3,2}
26	87	0	failed	{4}
26	88	1	failed	{3,2}
26	89	2	failed	{4}
26	90	3	failed	{3,2}
27	91	0	failed	{4}
27	92	1	failed	{3,2}
27	93	2	failed	{4}
27	94	3	failed	{3,2}
28	95	0	failed	{4}
28	96	1	failed	{3,2}
28	97	2	failed	{4}
28	98	3	failed	{3,2}
29	95	0	failed	{4}
29	96	1	failed	{3,2}
29	97	2	failed	{4}
29	98	3	failed	{3,2}
30	99	0	failed	{4}
30	100	1	failed	{3,2}
30	101	2	failed	{4}
30	102	3	failed	{3,2}
31	99	0	failed	{4}
31	100	1	failed	{3,2}
31	101	2	failed	{4}
31	102	3	failed	{3,2}
32	103	0	failed	{4}
32	104	1	failed	{3,2}
32	105	2	failed	{4}
32	106	3	failed	{3,2}
32	107	4	failed	{4}
32	108	5	failed	{3,2}
32	109	6	failed	{4}
32	110	7	failed	{3,2}
33	111	0	failed	{4}
33	112	1	failed	{3,2}
33	113	2	failed	{4}
33	114	3	failed	{3,2}
33	115	4	failed	{4}
33	116	5	failed	{3,2}
34	117	0	failed	{4}
34	118	1	failed	{3,2}
34	119	2	failed	{4}
34	120	3	failed	{3,2}
35	121	0	failed	{4}
35	122	1	failed	{3,2}
35	123	2	failed	{4}
35	124	3	failed	{3,2}
35	125	4	failed	{4}
\.


--
-- Data for Name: epoch_data; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.epoch_data (id, seed, ledger_hash_id, total_currency, start_checkpoint, lock_checkpoint, epoch_length) FROM stdin;
1	2va9BGv9JrLTtrzZttiEMDYw1Zj6a6EHzXjmP9evHDTG3oEquURA	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	1
2	2vafPBQ3zQdHUEDDnFGuiNvJz7s2MhTLJgSzQSnu5fnZavT27cms	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NL3XjAWeUxbRuPKQzBm9atkFewr2bJ8rypukjx1CqFwFyr7y5Bc	2
3	2vav9RgFm94enRgGY2DdCpYXNcveaq56xiBzk5sHmuegyJQXAkvA	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKrHjCkRBn5f4QkMdZ6gWf9Rs1piukbzUJ86LPhN9bSrWvV7iF3	3
4	2vboHveE5jdsQDgPG7qhFr4yRZ5arxx5YQttbaaqVApoLMznjPcC	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NLmWMMYeojxR3gUyvouiJRMmTM6mjYmCvCBbXo9su38YVyJDZvQ	4
5	2vbgReBLU9gWaEQ87r7mFhaW62REmTZwo5mYZnZYGa88hAcjqgPy	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NLLB8jdsrWZr8ZiRsJHjGkgABzMojwp7SPPSWQEZ2iDh93bPRUW	5
6	2vafp7F9aCzBybDxzw4uYrTThwgv9pDq15gvemi3VwFjFeBui4sm	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKDdjh9AedCk96X1y9ZiDE2MTYGz4uUTBL5buHGW9QSeS9pMZ57	6
7	2vbAcqsq74r1jTn9RqzHRvUrf3h2czu6wJPN6yAwEWqYhGEbCtZN	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKDdjh9AedCk96X1y9ZiDE2MTYGz4uUTBL5buHGW9QSeS9pMZ57	6
8	2vbuC7gTDMvz4jWXyFAKeiRDJPiX5x5Mzna9TtxE6eST8tyAZ8Gt	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKv66BP6Fr1UN8jcmNnh96J3MVhs5h8m5pMLvetYbCMAQAUfbEM	7
9	2vaYUtVYVpzn7F9hcn1KU6EJunMH1VNvnndKNwboFz65y2Fo9QEy	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKv66BP6Fr1UN8jcmNnh96J3MVhs5h8m5pMLvetYbCMAQAUfbEM	7
10	2vab9HaSnwmkLdcA5M4kE6ScAft4DKQNdpFSJea15K7oUMi9BGTt	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NLQewh8JL2jL1LckA4Xsvgc9NS3FUzuy175LEMGPLrck2dAnskH	8
11	2vaRdu2vE4VV5JsUMJ7RPSPrWAvSazCRiCabtnUQpcavZVkpfK8d	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NLQewh8JL2jL1LckA4Xsvgc9NS3FUzuy175LEMGPLrck2dAnskH	8
12	2vbR27cNG1m6RqRzpS8tXjjc76hwuipZd7yBJvcFizjwaAXteDpK	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NL49gTWTg8NBn2SpWTdx6qjYXYsmTfAnYowJCYgRCFbyFLpZesK	9
13	2vbGuWdDUC7MeoXRc3yKMMcsG8Ejd6P2sGmYxLNHS8ojH25AKvE6	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NL49gTWTg8NBn2SpWTdx6qjYXYsmTfAnYowJCYgRCFbyFLpZesK	9
14	2vbuLuXd2Z9jh9SiCpbU9aWnASsuk68wnACjUXsPuwpktE67jXYJ	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKRFJeSR8qaMJdMqaGChETNCMFiGfLvgZ9rMpXWypWW1Xd4LKSC	10
15	2vaz1wzNC2NDDh9Li2kZtJotRvsASpu93YQ6pvncDwWg93kqmyEK	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKRFJeSR8qaMJdMqaGChETNCMFiGfLvgZ9rMpXWypWW1Xd4LKSC	10
16	2varHnpot13VoG1WDs9YH8Gp2bkP2k9kVAru1RUG5vYTirTx8tHZ	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKKLEBKZmqBLzZ5sVsvZL3RwS4GWVFREPmWq4jzQz8EBxAsCWGM	11
17	2vasivGjyJWdW7PApMpaKUGP8vGVAp5y8Bvk8ktWL4BzgUWzzpoc	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKVYS4KEwnM11ArBqtXcbpar5UY7nhA6H8C86bZGNasi5Teci9T	12
18	2vaKFG1TDhCcZvUJ5wF9YhBNi9T9MNVXDMdphg3ha5u1Pz5ddM8E	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NL3RNfU6Y6QrMRHH7YdWfhoiGFnvnqpWhxgCqaNSTHKQUFbGmUA	13
19	2vbL1jUxdCcwKEMcqb4uPLaz7tL1Ug2FF9SZqCG8RQqh8UbsJb2f	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKjmdiFrXhiJfCKpbzEBdRyAknyrYdAr4tbsVZvuunvGgmwBBgW	14
20	2vbgnCyji9owABb7Ngc6kZRY8o9yGGf6gt5e9L2VSBJrV3goUZ6i	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKjmdiFrXhiJfCKpbzEBdRyAknyrYdAr4tbsVZvuunvGgmwBBgW	14
21	2vbNbL3J6kFnpQEY3g2FX3W7jzAuK8jCB7mwqsGwePeE3vJpLfYL	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKjnY3kqfw3RCPM896DVt6hbR4ydiZyDG7Chx5DvQqCeSPnagLn	15
22	2vbj4J83oMnDfM9GjNcJ6kFXQsnoJFN4jJAZ6QFA8WDs47iySHp7	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKqVU5Sa6Ch5DR2qbSQ4EACU4fSSAKbjTd343BsWS4brnZY8zpv	16
23	2vbiXZPx4jCr6mnxBSqJ8wJQLodNsDS5sdMeCAxssKCgkQ5Gar93	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKqVU5Sa6Ch5DR2qbSQ4EACU4fSSAKbjTd343BsWS4brnZY8zpv	16
24	2vbGXCLm732wbNrVk6mhoMv4bxxVyrqdmHDLzaYtwhz9ffqa3PcZ	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NLDo2wEB9y6nvFr4m3rxr2Rb3GvG9EdWLFzVH2BJBTjxUTjmTS8	17
25	2vasHqJ1iJjdD88yTFqkpZv7wTnGc36WGkUBGmD28xvc3qHPm1ch	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyC9yDYN9cjN9k3mBCcJnAVBoSiMUHzX81Ew63DyUB1kD17kTX	18
26	2vbiCkUGQcJaNNBkUPUtAuAgzRvPirqLbN7VBtqP4qF54L693Axg	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyC9yDYN9cjN9k3mBCcJnAVBoSiMUHzX81Ew63DyUB1kD17kTX	18
27	2vb9R6X4VVFGCUWWyCF1c6C3exsqBH6U8npJHDNLZi9sd3W8U9Gd	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKK3ZNxtJx9cpdF2R8h843piGsYUoMPd2mvocHhN48JPn7pL821	19
28	2vaSyN4ghArwCZNHbvafgs5sd6SckFiP64vp5bVtsBzN5bnAEP1f	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NLkUz7PEs51843wRBWSDNLHNp7HKWo2KNim7ZVym6qRz5xA83oF	20
29	2vc4ivQsRFfmCbNB5huGwcCsxHatmHMttghD8jWtW8g6DALPjT8S	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NL74q2cTRGc6SDAM5qB3Qyie4UEnq1ZgNnAM2rgTX3Uyhsgoyv9	21
30	2vaS96JC3NimbEUVxwdeJ2kSmvicrFgsdrucWXqtEzfN2tSBjjK8	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NL74q2cTRGc6SDAM5qB3Qyie4UEnq1ZgNnAM2rgTX3Uyhsgoyv9	21
31	2vaDvxqrrNB4rm7oTGUrXKH8M13VURqbbQUbVjKosxziu1mqfkKJ	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	22
32	2vbttbmPeHmBQSyVwN9roLUKUMDemdtuoqdiqVrUuxhtMWQNHqEL	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	22
33	2vbttbmPeHmBQSyVwN9roLUKUMDemdtuoqdiqVrUuxhtMWQNHqEL	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	23
34	2vbttbmPeHmBQSyVwN9roLUKUMDemdtuoqdiqVrUuxhtMWQNHqEL	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	24
35	2vbttbmPeHmBQSyVwN9roLUKUMDemdtuoqdiqVrUuxhtMWQNHqEL	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	25
36	2vbttbmPeHmBQSyVwN9roLUKUMDemdtuoqdiqVrUuxhtMWQNHqEL	1	23167003000001000	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x	3NKyKPhyuypySFpmvDur7wGVtEkFpSjZJjsHv6HPYsdZtTf1MpjC	26
\.


--
-- Data for Name: genesis_accounts; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.genesis_accounts (genesis_height, public_key, token, balance, nonce, initial_minimum_balance, cliff_time, cliff_amount, vesting_period, vesting_increment) FROM stdin;
\.


--
-- Data for Name: internal_commands; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.internal_commands (id, command_type, receiver_id, fee, hash) FROM stdin;
1	coinbase	4	360000000000	5JuwPec3jw9eHD2D7tYy6gbLW7WRZ3GAKtwgyU5qk7DY2ffkc2GJ
2	coinbase	3	360000000000	5Juee8JB5miwaw6urib8BLzccbU4qeDSYm7qL6bhniRpPwHHyGpd
3	fee_transfer	4	10500000000	5JuR8BkcQ1pdqS5patm7PuTfcEf5hePv61YoGcCfTaszRyZdD4A5
4	fee_transfer	3	10500000000	5Jv5Y37anPPFyKHcvXauM9bDfvscREurYBJg2v9M5MqEyKnTL9i3
5	fee_transfer	4	20500000000	5JvLouQo4dWmcEQA3Jy7xWsCk7mwqkijehz4TCSbr6576qSkoTZW
6	fee_transfer	3	20500000000	5JvRoAWKu3FbcJEZWwcU7eDG6kyL5szw1giCAHGoEVdaf9YvYH8T
7	fee_transfer	3	51250000000	5Jv1vSGup3YoyWcN6MP543zeSavRoBhSJL4RZsMkoPtGAmT6JZ9x
8	fee_transfer	4	51250000000	5Ju8yPoe8iUW9VioE4ZnnQT8jCzwyFiSbqgcamVS9XDuvHDMdUDA
9	fee_transfer	4	30750000000	5JtpWi56FthE5pf4D3X1txJSzy2sdoYWEgHDyrMTn4swoFxKtacW
10	fee_transfer	3	25500000000	5Ju7rCnY8Jscn9KJhtx4iWPsP6GTFR2qPLHpWKA6GdE1kXXBrHnJ
11	fee_transfer	3	46250000000	5JtsakdwogYWtXeiVJSrdWx8B16pcjruV1CKMcNJZ7ma4LkbHEkY
12	fee_transfer	4	63500000000	5JuXXvp42bG5FYJZVVze6GKUYT4eHEpDYVQ4aigzHAxGeRt5Uok6
13	fee_transfer	3	63500000000	5JuU8QeAncnnhk9RvWVKGWgc7oHH3Ak4Fqgf8cbAFR8kP7veX6bN
14	fee_transfer	4	60500000000	5Jtt923czDzHuq8KNXM5PYwjtgMb1hmqSvWHv9G22knX6MDdA5Sn
15	fee_transfer	3	20000000000	5Ju6st1dYZcopB6R4CV366WcHzQvewjfMjPhA4dzrix28ZdLBCtV
16	fee_transfer	3	40750000000	5Jv6YGSMj7uskKQR2M9DuL8QGmNGxKRzbgRMpx2GFaAMbtU1zjco
17	fee_transfer	4	20000000000	5Ju3E1Z8TkBiBMzznAwrtFfmSUp3mSBrGA7pLc9aN31BYQb8gbpM
18	fee_transfer	4	40750000000	5Jtv44mZLdhTecoJkjS31V9Pvh48Wug6v5hDvf6MLB4oBXVe6ZT4
19	fee_transfer	4	30500000000	5JunkM8B9BmoKXNtABk8QLda2QLEJCz6G9FKbPJnmpLUMkLUwSY3
20	fee_transfer	3	41000000000	5JuPZ2qQwsC7MQRWTwyjGDCjUSUXS6nce2rzNWEduJi6aQxGk1PW
21	fee_transfer	4	25750000000	5Jv8DD8oigL1X84mVbA1VCmExNLeLxTHARWZXjQ6ZmH3nKstfbL4
\.


--
-- Data for Name: protocol_versions; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.protocol_versions (id, transaction, network, patch) FROM stdin;
1	4	1	0
2	4	0	1
\.


--
-- Data for Name: public_keys; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.public_keys (id, value) FROM stdin;
1	B62qiy32p8kAKnny8ZFwoMhYpBppM1DWVCqAPBYNcXnsAHhnfAAuXgg
2	B62qmQ6GxqvhqLJmUwbncu3cZS4Vi3JU9jRDFhmjzc7dd9ddgVN3bim
3	B62qnmmc9P2YjrwF6Kj79rkPJswPFAkyU6Vr25uFv6fT87QSUrvLer6
4	B62qkW8oj5ZiXgrgp6oBdxhXtGuouGbrQihk6ypAdCt2JadupLoRAyJ
5	B62qrgpb5i6G4boFnPdfn5DChuGMc9mWw1Xuvw7H5mftZ9WRA5x9ysQ
6	B62qj8fUWMC83dRfJQ89y9y3Sj5xZjB8HJ987Wq4jgG1WYhJbevNYf9
7	B62qiproszo1RY1p33SiruHXKFPJeTjQWiV2yDwD5FTXX17bYL6vgFH
8	B62qnBSCR8LF8updR3DUiEVnpe5DqkjdfVcEhiNq7aUf4MCDUorWqo4
9	B62qmXSzjrGfALBKFpKqut8d3kugF9JeHDB2j3ytRKLBepYKd4sUU9S
\.


--
-- Data for Name: snarked_ledger_hashes; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.snarked_ledger_hashes (id, value) FROM stdin;
1	jxhUqYbAxknuvpit9snSk6P8xfuTdLd7Tsj6rAbVXhzW6nFBaVY
\.


--
-- Data for Name: timing_info; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.timing_info (id, account_identifier_id, initial_minimum_balance, cliff_time, cliff_amount, vesting_period, vesting_increment) FROM stdin;
1	1	0	0	0	0	0
2	2	0	0	0	0	0
3	3	0	0	0	0	0
4	4	0	0	0	0	0
5	5	0	0	0	0	0
6	6	0	0	0	0	0
7	7	0	0	0	0	0
8	8	0	0	0	0	0
\.


--
-- Data for Name: token_symbols; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.token_symbols (id, value) FROM stdin;
1	\\x
\.


--
-- Data for Name: tokens; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.tokens (id, value, owner_public_key_id, owner_token_id) FROM stdin;
1	wSHV2S4qX9jFsLjQo8r1BsMLH2ZRKsZx6EJd1sbozGPieEC4Jf	\N	\N
\.


--
-- Data for Name: user_commands; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.user_commands (id, command_type, fee_payer_id, source_id, receiver_id, nonce, amount, fee, valid_until, memo, hash) FROM stdin;
1	payment	3	3	3	0	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuBF1BEnprehUg17rgv3RQH3Bnu7nmbYMgWTTVhicbX4mYAvYWm
2	payment	3	3	3	1	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuFtLBgL8BsWTwLoVoVvk7JH1gzwV8aj1G1a8DNbMKd3bTdRYQm
3	payment	3	3	3	2	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JukYrMnTjwZh9EhLLgxQdPPjeD3oUXom9WPGunzyqFXaVK7Xpek
4	payment	3	3	3	3	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuF67ugVRYKm66JXsJevUtWiTBUtRp4AuZLa1RG4KC7TmRoWyz1
5	payment	3	3	3	4	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuKj6vpC3ipbjC3rzpnaW2JFN1r1KniWSg2bw9fqm6X9NVN2PTS
6	payment	3	3	3	5	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtxLp1awrRkMEPE87F88afDDCwEMtTCNuf3ikUoLzz7tFuEAnnB
7	payment	3	3	3	6	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuJXVcD2Q97z3ocrmFtAKepNG5EF7BpKbWqTdom6raeXKdSAtHj
8	payment	3	3	3	7	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuWZWefkkgUsXPBv6tyPY98TFGgYJ3SWrdFmrfbshLjkFvJz6TY
9	payment	3	3	3	8	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtpYJsqTUhYd44GT42FQ1yrCegR2uasFYWd9FB7VkJZqP42XWDR
10	payment	3	3	3	9	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvJzEEHkrniRSqrNKpJZ7iMbfe9BEABvMGHBzpBFkDjARYieN8E
11	payment	3	3	3	10	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvS1UXPQMFc1o2hBbeyqBx8DudQkp6z1XDBkBcDghZLY3rQMExU
12	payment	3	3	3	11	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuZKr4y9g1TtgSVhjdmq3n3hfXXoG1SN3zYqm8WXLEBK7p19onR
13	payment	3	3	3	12	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju43YsXeHeWrBxkgCq1L9cAyFc5Qk8v6HXgj5mXZmQZe23rtqDL
14	payment	3	3	3	13	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuUSDoh7Hj69Yix4n7tw4R3b4m8UQRDfoZGXWoNH9tpou2mARdt
15	payment	3	3	3	14	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvKtKZxtT4wF1HotwtCEVW1d7hHfzWq6Sy95tknN7TbjijCotUA
16	payment	3	3	3	15	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv7TAcRzK5ZFGbjDvfQ4y9TxHv5xhzYScfbzgM3xtw3Nu6j7Qwm
17	payment	3	3	3	16	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuaJFr2qvGfALwVnyhDgkvWQZ9c5Lq3vZfBCPPPEf1HEhFtqzBE
18	payment	3	3	3	17	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuJkEbiStQ5YutrVvvDd6GNmBYJ4wCswG2xjoiNzBVAqaXBCbWa
19	payment	3	3	3	18	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvJimLAneW2yfb6CAw8gcEzX5ptssgdUbbD29qUYn3rVXf4o1c1
20	payment	3	3	3	19	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvR3rDqY3xhXvkVfqbHTbKaQTxyvjTgNnt4ZGUHqZvTx7eQDTJh
21	payment	3	3	3	20	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv9Di19uZ9zV6Y4WZVGBecqEzHLsMAJsTi1uByViqGNq3Ksq3JG
22	payment	3	3	3	21	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvDrxEPFJNC4jZJGfN6oZjGf6bXvuvJd7Biyusu4Qi1yUvXWiMh
23	payment	3	3	3	22	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju1reh1izodHRBFVKQ9DAfQSFZ3cgkVkSoEUU1MHimGSRvCJEiX
24	payment	3	3	3	23	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuRuFHTSxSupuLxV3tjNpaqV2RiPBXW964DDETVANJrCV7z3HV2
25	payment	3	3	3	24	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuLuZyyMxAN9LMo8Hdrz9svrSi9CMR89RC5ZesXT64CAHqRFxhH
26	payment	3	3	3	25	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju71RNBi7Dkuyj9utxT3BvMrVHyFMxsrtgdVgAJ8FK9NNEgQM7H
27	payment	3	3	3	26	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuCRUGYVhN2QBw8eGYh1zHW7Jd5wYgjHWWxwD2Nwf71Hcwar4JS
28	payment	3	3	3	27	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtVajCQsag5M8W3N1L3BqnAJz4HGLrME1cAdPJpmwaqsLu34Ma6
29	payment	3	3	3	28	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuLHpjNf34caPDLnioMwG1UZmf4yzatW5N5rBqZADuWUHd3wrCo
30	payment	3	3	3	29	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtjSaXByMyUqRvXnmGDh2mdiMohaE1iRkj6GLqsgfUjpsLZM5mV
31	payment	3	3	3	30	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jtio71cL7VbBWTi837oURCBhCi4x7f8EJNHKYn8iAHdYZPSZauo
32	payment	3	3	3	31	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuVSu2EVeeeeXcFPswbe5K136g39sHejbAkuRV8MFfKyp5Bs8Pd
33	payment	3	3	3	32	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jtyaaipo6QJbTDwcZH3cFTzQJD7ZyoYzwjXwCzAF4AZvEcgi3Cf
34	payment	3	3	3	33	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JthCHvFXsiLGg7dxPUCANvGbK8G8X8xarbw2vV17Q93QsgwLKhz
35	payment	3	3	3	34	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvK3YM7jQyoV3YUA3wfiqs94YgnSNSdrXPnmGAFgLwfDv5LTMMX
36	payment	3	3	3	35	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jur1UjHyG948dbLJKWWiXtjLn5YPc74Ci1GViZZbVNKW5Zbcw6S
37	payment	3	3	3	36	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvA19mPmhHJ13LWqEqoStmnrJugsURnu8PxcWZkWyRmsq5LVYHD
38	payment	3	3	3	37	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuNtEK3R4NZud7qEVPyKQ13TT5wBPjManXUSMsa2m9oucCfnyuF
39	payment	3	3	3	38	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuG3W2LRvgohpPNA663W7RAhTkkTVVXhtJgiddRy9Pn6BqQtsfF
40	payment	3	3	3	39	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuuT9FPFWwRwVJqFDbCDYvQmrDR7ULPygbCGAkJCF9NZNrQpwtj
41	payment	3	3	3	40	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtYUjk1o4k9ipQe9LK7eR7V1fLj9PQxx5wjafgP2JUeqBiGm8Kz
42	payment	3	3	3	41	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju15a2UWucP4hJZgK7zGmeLa7JSbadFWQYPN2hD3VswcwJokcyp
43	payment	3	3	3	42	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuHsPLaLGEzxBVYKXPxnh9SAN4dpkRRAp9d8bRnJm9NusFvezbK
44	payment	3	3	3	43	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtoB3CaQ2cks9vibM81oubgw8PBShXGwKgTKHSfmYCTNYhPaoiT
45	payment	3	3	3	44	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuXvyQymuKshoA4iFN7HjYgG2J9xNe65xffBZomWctKhBDMEmr2
46	payment	3	3	3	45	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JunuVoe9vD1tXEgKzHm3myBNVHxxiLf5sC8LhVqSz6xBxRKyhwd
47	payment	3	3	3	46	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JukcVrokvqQMzw2rqTCzrYLftXZQdMYHr7a7h1aksfZfqFduuxd
48	payment	3	3	3	47	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuVrNfgmUGJqJUuNw7cFYcvmaZpKnZ43TjXEVMoAmSXiQnFiBpq
49	payment	3	3	3	48	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvQuMRwFZ94f9vrf3BH2885UviynD4QN11n4aHMbgU1f5CaT6ja
50	payment	3	3	3	49	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Juh6e6YibRDXnGnmGJCa32yEMPTbHptfQeyRFVub6bqSrAJZTtM
51	payment	3	3	3	50	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Juk67Ctmkb4V1j8q1vmxuAnwoioyzj4vGVAp3nZajjaYpv99mXD
52	payment	3	3	3	51	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuzjWpwmSKCWNxXQCnpww7LgiGUv2FnzW3YRRSQeuYx2rwsXBRu
53	payment	3	3	3	52	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jtx15LjoyrJrpDo2q2yZReNRKhys7AUmQwQ5JSxfe3MupMRjC8J
54	payment	3	3	3	53	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju3gHMk5SwCA7Yac53acbHQqS7cYXVd1mFjQFunZCiSRPMeKzM5
55	payment	3	3	3	54	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvQkVG8UiAPx9X95EWguCkB2GH5zJv1YwB9Brsd7CQcrawXsX3Q
56	payment	3	3	3	55	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv7zEEmYUDF6xLDcdqZQKXHKxjHESCRcvfbdW7txUXhM9tv6yQE
57	payment	3	3	3	56	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jupby5aTBd7vwpMx4XDnnsf2cgLHL6EfCq8Py9F2YrrDSax7n45
58	payment	3	3	3	57	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jut78a9DjnXE1qrHobZFcbcP7titxRtbZL38NVcxwUmi6LE8t83
59	payment	3	3	3	58	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jutfr2R3rdWwyvarXpmDGde84Zgym2N6D4NLpttX1TES9AH4VZB
60	payment	3	3	3	59	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuXfRnNkFgR38Ubs5x7qizrMx2QoqXqSi5iWXuAZFehKy45V6Fx
61	payment	3	3	3	60	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtwZUHsqqRaZ8QwPCZ8RmnYLn25LgMh1BCCfqUpoBhuAn1SgBuQ
62	payment	3	3	3	61	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv2md8EeqmrTXhDtxPGBfXNATCDes6ABAVRJfT3xS4SUVxN7NSa
63	payment	3	3	3	62	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JujjPgW63Fvoet5e1okwRyMg8uuFSJw9xRVFiuiRGanzaw5kbcu
64	payment	3	3	3	63	1000000000	250000000	\N	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuWw16Rt5WPjrQnuxhCbN83e4whdUyNSTM49jQo62hsMgazTSRL
\.


--
-- Data for Name: voting_for; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.voting_for (id, value) FROM stdin;
1	3NK2tkzqqK5spR2sZ7tujjqPksL45M3UUrcA4WhCkeiPtnugyE2x
\.


--
-- Data for Name: zkapp_account_precondition; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_account_precondition (id, balance_id, nonce_id, receipt_chain_hash, delegate_id, state_id, action_state_id, proved_state, is_new) FROM stdin;
1	\N	1	\N	\N	1	\N	\N	\N
2	\N	\N	\N	\N	1	\N	\N	\N
3	\N	2	\N	\N	1	\N	\N	\N
4	\N	3	\N	\N	1	\N	\N	\N
5	\N	4	\N	\N	1	\N	\N	\N
6	\N	5	\N	\N	1	\N	\N	\N
7	\N	6	\N	\N	1	\N	\N	\N
8	\N	7	\N	\N	1	\N	\N	\N
9	\N	8	\N	\N	1	\N	\N	\N
10	\N	9	\N	\N	1	\N	\N	\N
11	\N	10	\N	\N	1	\N	\N	\N
12	\N	11	\N	\N	1	\N	\N	\N
13	\N	12	\N	\N	1	\N	\N	\N
14	\N	13	\N	\N	1	\N	\N	\N
15	\N	14	\N	\N	1	\N	\N	\N
16	\N	15	\N	\N	1	\N	\N	\N
17	\N	16	\N	\N	1	\N	\N	\N
18	\N	17	\N	\N	1	\N	\N	\N
19	\N	18	\N	\N	1	\N	\N	\N
20	\N	19	\N	\N	1	\N	\N	\N
21	\N	20	\N	\N	1	\N	\N	\N
22	\N	21	\N	\N	1	\N	\N	\N
23	\N	22	\N	\N	1	\N	\N	\N
24	\N	23	\N	\N	1	\N	\N	\N
25	\N	24	\N	\N	1	\N	\N	\N
26	\N	25	\N	\N	1	\N	\N	\N
27	\N	26	\N	\N	1	\N	\N	\N
28	\N	27	\N	\N	1	\N	\N	\N
29	\N	28	\N	\N	1	\N	\N	\N
30	\N	29	\N	\N	1	\N	\N	\N
31	\N	30	\N	\N	1	\N	\N	\N
32	\N	31	\N	\N	1	\N	\N	\N
33	\N	32	\N	\N	1	\N	\N	\N
34	\N	33	\N	\N	1	\N	\N	\N
35	\N	34	\N	\N	1	\N	\N	\N
36	\N	35	\N	\N	1	\N	\N	\N
37	\N	36	\N	\N	1	\N	\N	\N
38	\N	37	\N	\N	1	\N	\N	\N
39	\N	38	\N	\N	1	\N	\N	\N
40	\N	39	\N	\N	1	\N	\N	\N
41	\N	40	\N	\N	1	\N	\N	\N
42	\N	41	\N	\N	1	\N	\N	\N
43	\N	42	\N	\N	1	\N	\N	\N
44	\N	43	\N	\N	1	\N	\N	\N
45	\N	44	\N	\N	1	\N	\N	\N
46	\N	45	\N	\N	1	\N	\N	\N
47	\N	46	\N	\N	1	\N	\N	\N
48	\N	47	\N	\N	1	\N	\N	\N
49	\N	48	\N	\N	1	\N	\N	\N
50	\N	49	\N	\N	1	\N	\N	\N
51	\N	50	\N	\N	1	\N	\N	\N
52	\N	51	\N	\N	1	\N	\N	\N
53	\N	52	\N	\N	1	\N	\N	\N
54	\N	53	\N	\N	1	\N	\N	\N
55	\N	54	\N	\N	1	\N	\N	\N
56	\N	55	\N	\N	1	\N	\N	\N
57	\N	56	\N	\N	1	\N	\N	\N
58	\N	57	\N	\N	1	\N	\N	\N
59	\N	58	\N	\N	1	\N	\N	\N
60	\N	59	\N	\N	1	\N	\N	\N
61	\N	60	\N	\N	1	\N	\N	\N
62	\N	61	\N	\N	1	\N	\N	\N
63	\N	62	\N	\N	1	\N	\N	\N
\.


--
-- Data for Name: zkapp_account_update; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_account_update (id, body_id) FROM stdin;
1	1
2	2
3	3
4	4
5	5
6	6
7	7
8	8
9	9
10	10
11	11
12	12
13	13
14	14
15	15
16	16
17	17
18	18
19	19
20	20
21	21
22	22
23	23
24	24
25	25
26	26
27	27
28	28
29	29
30	30
31	31
32	32
33	33
34	34
35	35
36	36
37	37
38	38
39	39
40	40
41	41
42	42
43	43
44	44
45	45
46	46
47	47
48	48
49	49
50	50
51	51
52	52
53	53
54	54
55	55
56	56
57	57
58	58
59	59
60	60
61	61
62	62
63	63
64	64
65	65
66	66
67	67
68	68
69	69
70	70
71	71
72	72
73	73
74	74
75	75
76	76
77	77
78	78
79	79
80	80
81	81
82	82
83	83
84	84
85	85
86	86
87	87
88	88
89	89
90	90
91	91
92	92
93	93
94	94
95	95
96	96
97	97
98	98
99	99
100	100
101	101
102	102
103	103
104	104
105	105
106	106
107	107
108	108
109	109
110	110
111	111
112	112
113	113
114	114
115	115
116	116
117	117
118	118
119	119
120	120
121	121
122	122
123	123
124	124
125	125
126	126
127	127
\.


--
-- Data for Name: zkapp_account_update_body; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_account_update_body (id, account_identifier_id, update_id, balance_change, increment_nonce, events_id, actions_id, call_data_id, call_depth, zkapp_network_precondition_id, zkapp_account_precondition_id, zkapp_valid_while_precondition_id, use_full_commitment, implicit_account_creation_fee, may_use_token, authorization_kind, verification_key_hash_id) FROM stdin;
1	5	1	-1000000000000	t	\N	\N	1	0	1	1	\N	f	f	No	Signature	\N
2	9	2	999000000000	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
3	5	1	-1000000000	t	\N	\N	1	0	1	1	\N	f	f	No	Signature	\N
4	9	1	1000000000	f	\N	\N	1	0	1	2	\N	f	f	No	None_given	\N
5	9	3	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
6	5	1	-1000000000	t	\N	\N	1	0	1	3	\N	f	f	No	Signature	\N
7	9	4	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
8	5	1	-1000000000	t	\N	\N	1	0	1	4	\N	f	f	No	Signature	\N
9	9	5	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
10	5	1	-1000000000	t	\N	\N	1	0	1	5	\N	f	f	No	Signature	\N
11	9	6	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
12	5	1	-1000000000	t	\N	\N	1	0	1	6	\N	f	f	No	Signature	\N
13	9	7	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
14	5	1	-1000000000	t	\N	\N	1	0	1	7	\N	f	f	No	Signature	\N
15	9	8	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
16	5	1	-1000000000	t	\N	\N	1	0	1	8	\N	f	f	No	Signature	\N
17	9	9	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
18	5	1	-1000000000	t	\N	\N	1	0	1	9	\N	f	f	No	Signature	\N
19	9	10	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
20	5	1	-1000000000	t	\N	\N	1	0	1	10	\N	f	f	No	Signature	\N
21	9	11	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
22	5	1	-1000000000	t	\N	\N	1	0	1	11	\N	f	f	No	Signature	\N
23	9	12	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
24	5	1	-1000000000	t	\N	\N	1	0	1	12	\N	f	f	No	Signature	\N
25	9	13	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
26	5	1	-1000000000	t	\N	\N	1	0	1	13	\N	f	f	No	Signature	\N
27	9	14	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
28	5	1	-1000000000	t	\N	\N	1	0	1	14	\N	f	f	No	Signature	\N
29	9	15	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
30	5	1	-1000000000	t	\N	\N	1	0	1	15	\N	f	f	No	Signature	\N
31	9	16	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
32	5	1	-1000000000	t	\N	\N	1	0	1	16	\N	f	f	No	Signature	\N
33	9	17	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
34	5	1	-1000000000	t	\N	\N	1	0	1	17	\N	f	f	No	Signature	\N
35	9	18	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
36	5	1	-1000000000	t	\N	\N	1	0	1	18	\N	f	f	No	Signature	\N
37	9	19	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
38	5	1	-1000000000	t	\N	\N	1	0	1	19	\N	f	f	No	Signature	\N
39	9	20	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
40	5	1	-1000000000	t	\N	\N	1	0	1	20	\N	f	f	No	Signature	\N
41	9	21	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
42	5	1	-1000000000	t	\N	\N	1	0	1	21	\N	f	f	No	Signature	\N
43	9	22	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
44	5	1	-1000000000	t	\N	\N	1	0	1	22	\N	f	f	No	Signature	\N
45	9	23	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
46	5	1	-1000000000	t	\N	\N	1	0	1	23	\N	f	f	No	Signature	\N
47	9	24	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
48	5	1	-1000000000	t	\N	\N	1	0	1	24	\N	f	f	No	Signature	\N
49	9	25	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
50	5	1	-1000000000	t	\N	\N	1	0	1	25	\N	f	f	No	Signature	\N
51	9	26	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
52	5	1	-1000000000	t	\N	\N	1	0	1	26	\N	f	f	No	Signature	\N
53	9	27	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
54	5	1	-1000000000	t	\N	\N	1	0	1	27	\N	f	f	No	Signature	\N
55	9	28	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
56	5	1	-1000000000	t	\N	\N	1	0	1	28	\N	f	f	No	Signature	\N
57	9	29	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
58	5	1	-1000000000	t	\N	\N	1	0	1	29	\N	f	f	No	Signature	\N
59	9	30	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
60	5	1	-1000000000	t	\N	\N	1	0	1	30	\N	f	f	No	Signature	\N
61	9	31	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
62	5	1	-1000000000	t	\N	\N	1	0	1	31	\N	f	f	No	Signature	\N
63	9	32	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
64	5	1	-1000000000	t	\N	\N	1	0	1	32	\N	f	f	No	Signature	\N
65	9	33	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
66	5	1	-1000000000	t	\N	\N	1	0	1	33	\N	f	f	No	Signature	\N
67	9	34	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
68	5	1	-1000000000	t	\N	\N	1	0	1	34	\N	f	f	No	Signature	\N
69	9	35	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
70	5	1	-1000000000	t	\N	\N	1	0	1	35	\N	f	f	No	Signature	\N
71	9	36	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
72	5	1	-1000000000	t	\N	\N	1	0	1	36	\N	f	f	No	Signature	\N
73	9	37	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
74	5	1	-1000000000	t	\N	\N	1	0	1	37	\N	f	f	No	Signature	\N
75	9	38	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
76	5	1	-1000000000	t	\N	\N	1	0	1	38	\N	f	f	No	Signature	\N
77	9	39	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
78	5	1	-1000000000	t	\N	\N	1	0	1	39	\N	f	f	No	Signature	\N
79	9	40	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
80	5	1	-1000000000	t	\N	\N	1	0	1	40	\N	f	f	No	Signature	\N
81	9	41	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
82	5	1	-1000000000	t	\N	\N	1	0	1	41	\N	f	f	No	Signature	\N
83	9	42	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
84	5	1	-1000000000	t	\N	\N	1	0	1	42	\N	f	f	No	Signature	\N
85	9	43	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
86	5	1	-1000000000	t	\N	\N	1	0	1	43	\N	f	f	No	Signature	\N
87	9	44	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
88	5	1	-1000000000	t	\N	\N	1	0	1	44	\N	f	f	No	Signature	\N
89	9	45	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
90	5	1	-1000000000	t	\N	\N	1	0	1	45	\N	f	f	No	Signature	\N
91	9	46	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
92	5	1	-1000000000	t	\N	\N	1	0	1	46	\N	f	f	No	Signature	\N
93	9	47	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
94	5	1	-1000000000	t	\N	\N	1	0	1	47	\N	f	f	No	Signature	\N
95	9	48	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
96	5	1	-1000000000	t	\N	\N	1	0	1	48	\N	f	f	No	Signature	\N
97	9	49	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
98	5	1	-1000000000	t	\N	\N	1	0	1	49	\N	f	f	No	Signature	\N
99	9	50	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
100	5	1	-1000000000	t	\N	\N	1	0	1	50	\N	f	f	No	Signature	\N
101	9	51	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
102	5	1	-1000000000	t	\N	\N	1	0	1	51	\N	f	f	No	Signature	\N
103	9	52	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
104	5	1	-1000000000	t	\N	\N	1	0	1	52	\N	f	f	No	Signature	\N
105	9	53	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
106	5	1	-1000000000	t	\N	\N	1	0	1	53	\N	f	f	No	Signature	\N
107	9	54	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
108	5	1	-1000000000	t	\N	\N	1	0	1	54	\N	f	f	No	Signature	\N
109	9	55	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
110	5	1	-1000000000	t	\N	\N	1	0	1	55	\N	f	f	No	Signature	\N
111	9	56	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
112	5	1	-1000000000	t	\N	\N	1	0	1	56	\N	f	f	No	Signature	\N
113	9	57	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
114	5	1	-1000000000	t	\N	\N	1	0	1	57	\N	f	f	No	Signature	\N
115	9	58	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
116	5	1	-1000000000	t	\N	\N	1	0	1	58	\N	f	f	No	Signature	\N
117	9	59	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
118	5	1	-1000000000	t	\N	\N	1	0	1	59	\N	f	f	No	Signature	\N
119	9	60	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
120	5	1	-1000000000	t	\N	\N	1	0	1	60	\N	f	f	No	Signature	\N
121	9	61	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
122	5	1	-1000000000	t	\N	\N	1	0	1	61	\N	f	f	No	Signature	\N
123	9	62	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
124	5	1	-1000000000	t	\N	\N	1	0	1	62	\N	f	f	No	Signature	\N
125	9	63	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
126	5	1	-1000000000	t	\N	\N	1	0	1	63	\N	f	f	No	Signature	\N
127	9	64	0	f	\N	\N	1	0	1	2	\N	t	f	No	Signature	\N
\.


--
-- Data for Name: zkapp_account_update_failures; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_account_update_failures (id, index, failures) FROM stdin;
1	2	{Cancelled}
2	1	{Account_nonce_precondition_unsatisfied}
3	2	{Invalid_fee_excess}
4	1	{Invalid_fee_excess}
\.


--
-- Data for Name: zkapp_accounts; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_accounts (id, app_state_id, verification_key_id, zkapp_version, action_state_id, last_action_slot, proved_state, zkapp_uri_id) FROM stdin;
\.


--
-- Data for Name: zkapp_action_states; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_action_states (id, element0, element1, element2, element3, element4) FROM stdin;
\.


--
-- Data for Name: zkapp_amount_bounds; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_amount_bounds (id, amount_lower_bound, amount_upper_bound) FROM stdin;
\.


--
-- Data for Name: zkapp_balance_bounds; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_balance_bounds (id, balance_lower_bound, balance_upper_bound) FROM stdin;
\.


--
-- Data for Name: zkapp_commands; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_commands (id, zkapp_fee_payer_body_id, zkapp_account_updates_ids, memo, hash) FROM stdin;
1	1	{1,2}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuwZEziyniDafU5vnH6LnWEH6hDJVuE4eE25Y2QZEJXoyuBTkJX
2	2	{3,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtjhxmJYXHeoxts2Gd7ioBVkciRPNFYUhWK4zdKYwEoSeE2BNfX
3	3	{5}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtX4GqYBrGxgTnUp4JqbUuHiE726fd67NgLMUmoC2AzWSGKNf8f
4	4	{6,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuRxhxjag9WgjUJgrKQcEaGzxVuCixTDeUAKkLAHmThReaeRQKU
5	5	{7}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JufPgQfdeM3jGoSB6AwhbSLyp3PBLVRN8oUFcbGprKosdEwsq8L
6	6	{8,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtvSvnFP1ZpwnYFNvw44iUuQpUM97vBKUQVFzJaN671VSkS7ybx
7	7	{9}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju5poPPSs5Rfn2H8qn8XzdWbwMXMmRw2z4ptmXfu9AENYWwJy5m
8	8	{10,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv48orWbPKywHPZXKp2ABV28EfNUEg1Y1PjMRP1YJvYyXAAgZNF
9	9	{11}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Juf9UMysWA8LLLDyGs4Zw78UEaNod6tfQLPA6eqFpGToLwuK834
10	10	{12,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtnybFitjjSW7JaD1JMgPpzK7RyVhncnEUsoMCQBxwZd2Ts7AS5
11	11	{13}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv2ap16xidXZRk7bHmt2dz6tXcCABS3eGR5yrXqWwW8dCHqGjLo
12	12	{14,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvNLGeN3LaoNrZaZc83wEaSsGHLY6QRqMfxGbqNHGWxV3ncsgzv
13	13	{15}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuYVu9tVDTGnCUWpGkdaxo3QaaGftV9ae9rEVd4mhoqfZuejBBH
14	14	{16,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jue5zYd8xfzunQhXw3PRbEEJ89QThACqXuWisHTN9cR5PRtXx6G
15	15	{17}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvQBd8g5GQ91xbb38jWjG3FydUhri1ovxAeksHibYfyN7FqSNPE
16	16	{18,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuB5bjqknzy8aUCGEXnCZKAeXv7QsNSX48HqeLYWerrGtLR9CUm
17	17	{19}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuzUM4cF5SdzaRiuY6egojF4xAt3N6yddnafKaYSN9q34iFMKMe
18	18	{20,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvEYMwXzB7cTtUoBCVt1P2E97Wk1L8XMNNNJKCvCyWE9wV9BBnR
19	19	{21}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuuncQ86pfCLMzZcko5ivmCFhkis3W6qzbyRerN3VRVm8ZWm7rJ
20	20	{22,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuW8ca8JPkkiTZcYj8fXLN6tr5ohyB9BhtWDyf9f1Ane1aL3XqP
21	21	{23}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuUAYia2UK4p3VpP617xs4WqQ1xM89byQGjBVtEs9dwvYqhphhQ
22	22	{24,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuZwSCKfYj8vjWfuua6zCHT6nYMCooYiJ5aRxZpg32YETJ8kh4q
23	23	{25}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Juzz96VQoi1M44Rh4L3o2jBkT8QoQucyZyxL8ZzbqjMjbXcwd5h
24	24	{26,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtwPAdqwRp6aRpaZ5CADyxzAhq5RbrsXDvqtgEkojPhVxyhuWbX
25	25	{27}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvNG3ML5r6CJi3ErqV2UmeXaFnapjVkabbdMqHcoJNWPBebX9zF
26	26	{28,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JthunjEPhJj7wBSt3kKLhkE6HWqifuE14H3ti6VLFhcVnoF89Ls
27	27	{29}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuzvAt15DmNzxHZp1xEhMJe7X9wPBHvWUvQZvNh8smif6FBZReS
28	28	{30,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtkJ4JVh3Aw3TJJWoDYxtPrVDWrng8AUtGpWMAeiLdtnR8s7qzz
29	29	{31}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvBWqVByyvGJWVggmNdNZ2BaWHGkdEo69CrCe4u9sM1qQ5tG1ex
30	30	{32,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuK7dWBdjzUC3gVhioK1LFr357saM3teDPvVqfepstrtmLDccEf
31	31	{33}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuX5zYdV1tuKcdM28taSDHvBAPto5YfpUuwmBnTc73hnZHgDLME
32	32	{34,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtnkwrLH4w22toXw5yRrr9ZDka2HxcZHycJHE51uQ8Ja86qU79B
33	33	{35}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuRMUaNp6RRDHrAokDdxkWg2Zgsh6JmGq2W8FTfLi2umDwk49Am
34	34	{36,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuGRNJ22xE3XATFgJvzsbBuB6qdXbaM7fCAGqLfLYjrhZCiUJVH
35	35	{37}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv6c36vtNUtKQWAQZ3XeWTbfNYLwKHpSGmANshPW3dktx5sXptm
36	36	{38,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuJZFdvU5ZiZmQhm5cPsS4S5bdbtKH9xVrfxWyx3H3ce5i94Pym
37	37	{39}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvD92dungUYVuzZZKevkn8znN3tDFySfWnHCpQqNHXzp7gz2DYw
38	38	{40,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuU5Ujgz3Mm7mfmjTDXad8YHoDq1sPLWgDxzm5Gf6soJ8ubA4rq
39	39	{41}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvE4nvziLdeCXHc6RnYxWoKdY6AMxqNgQgs9uaxYUE8GTy7LL6C
40	40	{42,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuRg65o7KZPKxSZwC2ku8vjFVeWyw1yYYPSHamu6JgLjW13SgzE
41	41	{43}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuB5A3V2TwHC5pbTiEsvesTuH9ShBemv5im2d6smwNAdCcXCP2s
42	42	{44,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuDqtHFBmpHp89qQ4wEjNY6mxCCvUpQZZetRCiqBg5QRAeeCABz
43	43	{45}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv54kirEDDsVVDCHqgVfNihPadFni4EATNeQCeRGzzF5pf9Dz5i
44	44	{46,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvQmBkjTJhDTcGceH2anpN8nXVZzwxByCo5pXYUWrver8Ne5UJ5
45	45	{47}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv7xHbzB6gVkAWwFgPUV2cd8wePBD2g7eARKrAxUeDSafoYVR5h
46	46	{48,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtaPKjw5BdbN6jzrNMPkDozWZmj4C1h8c5kMX3mSGcUKwkhZQwv
47	47	{49}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuP1f8T9tr1gSJuF2TvqBrv1FzDbPJhqhxu7Lb39GaXmVF12RmC
48	48	{50,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JusjhU6FTt9huLb92jcfWUjNWEanEJNFepAXsDfxe3rLUFXztub
49	49	{51}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju8aSLzELYfS1jrbcmQQHYg7rznoKY6RFoau9HdKoLqUyRUGYsC
50	50	{52,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuU6HZYJMEpkUQwMgXEFEJ9HjA5UFAYbzc9Qq5j1GGHsuCr1PSt
51	51	{53}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtoSrnTEA2Uvb7QrogBA8nD7u69TsvXHxkbQgMopnGsGnvbETeg
52	52	{54,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jtr164kZVCkUbiJowBchwkVC2hnpYBhAzWdkCgcZyRxF3nCVKLg
53	53	{55}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuMCK2VaWZpTgcYjKQRgbw5uFrnSjCWed2Um2ng5ivvCDn3mZxv
54	54	{56,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuvB1kE97WupXP8YS6WG8YYaajdhi1DPdyaB2FwTKkawueVkQBa
55	55	{57}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JujpxGTriZ6cZN627SvCXp7BaszDsa65FdBXZrjvihtHW4v5CTp
56	56	{58,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuYtt4ThZCVwKNGQHmKbQpjQyEjm2Jgo3uxJzFcVdymjexKhekD
57	57	{59}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtdghygNm5Jp9wTUXSjjV4JSccMuHFY2tggohYEwNAD9AMJdAXg
58	58	{60,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuWZ4nCuz9JBZgWf1hCn4Hbvm8FFejU6Sk982myTLz6pCFefmiF
59	59	{61}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuxqhzArxygedzeWEZfQH7dLWiujvJ2mJ7W3TZfhcHJPBe1Mtj9
60	60	{62,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuDqBDbUMMnuwiE2NeeBM9pDaZ27gSpHmS2yTExicgSiz5dQAgV
61	61	{63}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvATfjy8ctAdGgcCWpf79VP4GQyQHANEbefv8dPUcckhpQdAUfd
62	62	{64,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuQXoNKRNf8XKz8cbFAZeugxCzh2LvcRRuYTSTiPE1mLWVVb217
63	63	{65}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuohZ4PUPiLr9fndDGi3Ki5csZzreFSscrpdFsYgXSTHjvcRpip
64	64	{66,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JurUt7DJy6jk9kTSiL87THaoeWydHYwNyb6FM1AngiBUHTGQLHm
65	65	{67}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvKqNefzCzPzPDyoZ6bQvDZwCoW6yZ3askdU4v4KajVvR2LBfn3
66	66	{68,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju6M1BuQpYhvNFjLW1yf7kahSChNKjfzPwYCGxc7nchNuRJvtAE
67	67	{69}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Juro1kxGZjwhqY1CSoNMvM9DogeSLdF4wST7ff5pbdueL1nLNB9
68	68	{70,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jutmh5nFoi7W9UmCVWV2vFvf2cbp3cnjGYwyYkCCZzuE2HsLK8i
69	69	{71}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JurCjY7TWMeYvhtUnDEw1Qr2bUMd5oY7875CPBWoFvosP4yFctJ
70	70	{72,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuDeAurm7ibnKCTfVmBm2U8jmdhBPVRvkKrUayaPZQSbqCypgbY
71	71	{73}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtpDWqtbchTUmG1bCZBCFroj7da453PUWx4MhBxrBtghd88PX1k
72	72	{74,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuowdBYso7aUWUyJGbiKuSUMbKSa1vLzcmTWNfWMo7fGY2SVAJ4
73	73	{75}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuyzZWABKEwHPgPc9FB49j2h8tD2SxE1WzKtWNCSH9xJQfX8ymq
74	74	{76,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JujZWMPNBi96tm8pBkfymKYW5GyN15wWvvauGWRGvW2WMGzU3AQ
75	75	{77}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuN6ioRMbr6HZjkycjx1FP4YV7o1t6fqptmXdiZnkUYQxyKucEg
76	76	{78,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuPGrA1jm98cNJ8K59kmawgYEXThSup97GZko8haD5rrskrL1Zg
77	77	{79}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtxA62ynBikBqsrYbEniadAAgULaA1LKLWpEHF3zNBwFYkPF8Cu
78	78	{80,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JufMwtb1hL7ywHi9YxKak3YRfb633rxhA4HdN7wnP6EYcqt565V
79	79	{81}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv7HnzinN2q3fG1CNNWMLKbMHkJCY3bbQxG8LMGrzGU8wxvYPS9
80	80	{82,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju2cSR756EbdkHRudmWPeVMZRHTQHbzUNrKofCYMSqGVBDuC8xM
81	81	{83}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jun2E84dz3a3xFP8TYkCtZ5Hp1cqDKzYU4PEr9xheDT3DDFLPiR
82	82	{84,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv2Qo3GXwahgvLb8SCrqbRBQuK772prxu4FmQo6VQhFXM7m2LdN
83	83	{85}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuoXmyLMbS8sT9q8dLJJV8vkyoMm2WRPEh1FwukJasCD5rn86Pz
84	84	{86,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jud6FF5dL8x1dMwkUxzT4qxebkVEfkgjVoH9q43ALJeZvkRxSAH
85	85	{87}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuJwatWpKgr4wRoXcd3hD5o5UoB3krxM2gKLhhp4tmZTMEgA7G4
86	86	{88,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuJKxdwCqUc1EynworSJjX8kL5uVBpLYeetihHaMmv39nJXgnvC
87	87	{89}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JukAesZbTUWg7yegCrYo1qiWeVTpUKk8jBFK2nC46R7MApqYbiG
88	88	{90,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuGVgBwqjwa9GVDNNwKp5ZxC6LiEaTMWcNFKUrmbLoqdrDATAgB
89	89	{91}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvNmwpPGKABEnRpRSv5CfwTo8535XweLV4xw8YcvkqPjkZFV66F
90	90	{92,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jtb1YGDWvUCYVBeFCCDzBUbmFPWYUkQcFYS3jgdFni8evzfiXad
91	91	{93}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuoyVf3SdsQPZsVaV7wpmTwayh2NU6WEH7jvemMX2M4z3UDyLrT
92	92	{94,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtWXnzycbpGzu5q95ureD4fcBxDquLUrp9f5AeStwrFyDhNLX3b
93	93	{95}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvNxzZJ7kqdJy1vgozFSxDiD6jXjXZjnkY33ef6J5VWTkwNLy3x
94	94	{96,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvBD2xntmCDJ11qLyRpHqPHL1EccX4EXEQXT6TkFs4DdBJMJYUV
95	95	{97}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtyPf7fxyRd7iirYGpx1uoaxY8hdADHH92cGxM8Roh84DNkuoNf
96	96	{98,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuzAKcALKQXW7kRb3DCfX6peTGo8fExs9g823PvBTZFnfAyNBWc
97	97	{99}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JvMQrPDs5Af5Z4UvSYNt2fRriMmcbjsUXGgQ4NkBJMiDRRYqpeX
98	98	{100,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JudYLMtG6mz7tTaRis8d5gab95gBE2vUQ6VbmvdBJkRoC7e9eiN
99	99	{101}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuZzzaJWReQMP8jBm3HoAXQmuVBq2oX91Z22fuvsR1XDW8kHasy
100	100	{102,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtvUKKqbyNXY7hYCwVHDToBFxRX8LhobAMuz2uMWzBYQCE2AEV2
101	101	{103}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jv3dgfcR2ARjAoMvq6iSmqusWi3UpvYe2FBWGMt2mvi8M4FaX7h
102	102	{104,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuErtpd9RPhAvzyLbJ4e9W1KoSL41puZUECAoqJvHmrssPXqyW7
103	103	{105}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuPGzGgi23wcb9p1Baundw41NNf8i4rSdx4CxbRXDTgdy1Tz1Zs
104	104	{106,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JueKm2eZmPFz8EZz1g94EquLtiahd3P4geaN2XTvkgnt8ACJiZ8
105	105	{107}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuhpH3fwtCwVMrvKqrfk4PYpks393M5vPZz5BbYDeQahUwjAiNB
106	106	{108,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Juwec2UJxZmXnsE2pGHBvJnQ18PrnX4KojHvJJit9Nf7YJoTF5Z
107	107	{109}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuQb11avFS2Y5cJ9Z6FyhqUs1WF8fPENmXy4zwtgvpkrext7Vmr
108	108	{110,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtwbUyVPik1DXnG3ZQtTPKnbJ7kGRQFMYPZ4veX9mokjQXuEgdj
109	109	{111}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuAvhGLRigSTVMXMY9dsFonYxhN1etodyiNBWmwxsovvBeQYcFC
110	110	{112,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju4F76T7qkjZQfYYoSQaVV8fBRsP65K5BTNydACE7QJ3UZbDtNX
111	111	{113}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtYacoKpEza8KPtqfHFbJLfvKA2DE4jy22qhNcrXmB66XtTQzK2
112	112	{114,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JteXjcP1o6bgrc7iYXyq8i8xo6qBWyhqMKRQeuXWRJTCkX4Qp9R
113	113	{115}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jumr1Wv3ggbL3ahku6XL7sutLXVC8oxehtvpeyf4a84Lq7i18eR
114	114	{116,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtcJtnBhhMTosgDCDzS5FRQjmDcJ5NSFQVCHvzrqNHS7E9CPrGi
115	115	{117}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuBopZHT4dV1y6jkRNuPLAMqJWCEcEygG79sy7HcKAfuHhZmurj
116	116	{118,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuX865Zb8SFWzfrVTZPcZzSdPAJ9n9WJwjxtQQRqn3YPbhUvuic
117	117	{119}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Ju4SiLaH6CrFi6sMARBcGu2jgsPBEyeo54x7GL4ZgKSPeBinikg
118	118	{120,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JthsG8mtvx3D26obUhMARBrLQvFSw4utK39T9F2oSYtpzoh5Ctq
119	119	{121}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JufiKaNX8eneDmVusLRCFVeAVAZt2WkvLAqknkpzGWUQFiDYpzi
120	120	{122,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuN4STfj1b5HckvDCnAwaV6eAD6QwGwxm7utEZGsnbC5WJ7PEXN
121	121	{123}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5Jth2ejVqo2LJsdAt3Ai7keuCzdqCNZuiME82JgD7Ebk8MMZwoUB
122	122	{124,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtWpdzEUvPYqqzZyfc61qXZuNEx5trUd9ynrdazdeFBPZSxjq1q
123	123	{125}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JuFCaE5FHTu5KHqWdsdWkVogX2LC7aL9K9x2hpeYpT1X237FLWG
124	124	{126,4}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtxBXN9EYnqBb9svWgRXe3yJWzV28YhTrmsWVPMgQpS6LTTzy8C
125	125	{127}	E4YM2vTHhWEg66xpj52JErHUBU4pZ1yageL4TVDDpTTSsv8mK6YaH	5JtgLVF22JrMJJqeR7DtNiAdePFMworqPejNpnvoRwafPRTnvZyj
\.


--
-- Data for Name: zkapp_epoch_data; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_epoch_data (id, epoch_ledger_id, epoch_seed, start_checkpoint, lock_checkpoint, epoch_length_id) FROM stdin;
1	1	\N	\N	\N	\N
\.


--
-- Data for Name: zkapp_epoch_ledger; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_epoch_ledger (id, hash_id, total_currency_id) FROM stdin;
1	\N	\N
\.


--
-- Data for Name: zkapp_events; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_events (id, element_ids) FROM stdin;
\.


--
-- Data for Name: zkapp_fee_payer_body; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_fee_payer_body (id, public_key_id, fee, valid_until, nonce) FROM stdin;
1	8	5000000000	\N	0
2	8	5000000000	\N	1
3	8	5000000000	\N	2
4	8	5000000000	\N	3
5	8	5000000000	\N	4
6	8	5000000000	\N	5
7	8	5000000000	\N	6
8	8	5000000000	\N	7
9	8	5000000000	\N	8
10	8	5000000000	\N	9
11	8	5000000000	\N	10
12	8	5000000000	\N	11
13	8	5000000000	\N	12
14	8	5000000000	\N	13
15	8	5000000000	\N	14
16	8	5000000000	\N	15
17	8	5000000000	\N	16
18	8	5000000000	\N	17
19	8	5000000000	\N	18
20	8	5000000000	\N	19
21	8	5000000000	\N	20
22	8	5000000000	\N	21
23	8	5000000000	\N	22
24	8	5000000000	\N	23
25	8	5000000000	\N	24
26	8	5000000000	\N	25
27	8	5000000000	\N	26
28	8	5000000000	\N	27
29	8	5000000000	\N	28
30	8	5000000000	\N	29
31	8	5000000000	\N	30
32	8	5000000000	\N	31
33	8	5000000000	\N	32
34	8	5000000000	\N	33
35	8	5000000000	\N	34
36	8	5000000000	\N	35
37	8	5000000000	\N	36
38	8	5000000000	\N	37
39	8	5000000000	\N	38
40	8	5000000000	\N	39
41	8	5000000000	\N	40
42	8	5000000000	\N	41
43	8	5000000000	\N	42
44	8	5000000000	\N	43
45	8	5000000000	\N	44
46	8	5000000000	\N	45
47	8	5000000000	\N	46
48	8	5000000000	\N	47
49	8	5000000000	\N	48
50	8	5000000000	\N	49
51	8	5000000000	\N	50
52	8	5000000000	\N	51
53	8	5000000000	\N	52
54	8	5000000000	\N	53
55	8	5000000000	\N	54
56	8	5000000000	\N	55
57	8	5000000000	\N	56
58	8	5000000000	\N	57
59	8	5000000000	\N	58
60	8	5000000000	\N	59
61	8	5000000000	\N	60
62	8	5000000000	\N	61
63	8	5000000000	\N	62
64	8	5000000000	\N	63
65	8	5000000000	\N	64
66	8	5000000000	\N	65
67	8	5000000000	\N	66
68	8	5000000000	\N	67
69	8	5000000000	\N	68
70	8	5000000000	\N	69
71	8	5000000000	\N	70
72	8	5000000000	\N	71
73	8	5000000000	\N	72
74	8	5000000000	\N	73
75	8	5000000000	\N	74
76	8	5000000000	\N	75
77	8	5000000000	\N	76
78	8	5000000000	\N	77
79	8	5000000000	\N	78
80	8	5000000000	\N	79
81	8	5000000000	\N	80
82	8	5000000000	\N	81
83	8	5000000000	\N	82
84	8	5000000000	\N	83
85	8	5000000000	\N	84
86	8	5000000000	\N	85
87	8	5000000000	\N	86
88	8	5000000000	\N	87
89	8	5000000000	\N	88
90	8	5000000000	\N	89
91	8	5000000000	\N	90
92	8	5000000000	\N	91
93	8	5000000000	\N	92
94	8	5000000000	\N	93
95	8	5000000000	\N	94
96	8	5000000000	\N	95
97	8	5000000000	\N	96
98	8	5000000000	\N	97
99	8	5000000000	\N	98
100	8	5000000000	\N	99
101	8	5000000000	\N	100
102	8	5000000000	\N	101
103	8	5000000000	\N	102
104	8	5000000000	\N	103
105	8	5000000000	\N	104
106	8	5000000000	\N	105
107	8	5000000000	\N	106
108	8	5000000000	\N	107
109	8	5000000000	\N	108
110	8	5000000000	\N	109
111	8	5000000000	\N	110
112	8	5000000000	\N	111
113	8	5000000000	\N	112
114	8	5000000000	\N	113
115	8	5000000000	\N	114
116	8	5000000000	\N	115
117	8	5000000000	\N	116
118	8	5000000000	\N	117
119	8	5000000000	\N	118
120	8	5000000000	\N	119
121	8	5000000000	\N	120
122	8	5000000000	\N	121
123	8	5000000000	\N	122
124	8	5000000000	\N	123
125	8	5000000000	\N	124
\.


--
-- Data for Name: zkapp_field; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_field (id, field) FROM stdin;
1	0
2	1
3	2
4	3
5	4
6	5
7	6
8	7
9	8
10	9
11	10
12	11
13	12
14	13
15	14
16	15
17	16
18	17
19	18
20	19
21	20
22	21
23	22
24	23
25	24
26	25
27	26
28	27
29	28
30	29
31	30
32	31
33	32
34	33
35	34
36	35
37	36
38	37
39	38
40	39
41	40
42	41
43	42
44	43
45	44
46	45
47	46
48	47
49	48
50	49
51	50
52	51
53	52
54	53
55	54
56	55
57	56
58	57
59	58
60	59
61	60
62	61
\.


--
-- Data for Name: zkapp_field_array; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_field_array (id, element_ids) FROM stdin;
\.


--
-- Data for Name: zkapp_global_slot_bounds; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_global_slot_bounds (id, global_slot_lower_bound, global_slot_upper_bound) FROM stdin;
\.


--
-- Data for Name: zkapp_length_bounds; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_length_bounds (id, length_lower_bound, length_upper_bound) FROM stdin;
\.


--
-- Data for Name: zkapp_network_precondition; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_network_precondition (id, snarked_ledger_hash_id, blockchain_length_id, min_window_density_id, total_currency_id, global_slot_since_genesis, staking_epoch_data_id, next_epoch_data_id) FROM stdin;
1	\N	\N	\N	\N	\N	1	1
\.


--
-- Data for Name: zkapp_nonce_bounds; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_nonce_bounds (id, nonce_lower_bound, nonce_upper_bound) FROM stdin;
1	1	1
2	2	2
3	3	3
4	4	4
5	5	5
6	6	6
7	7	7
8	8	8
9	9	9
10	10	10
11	11	11
12	12	12
13	13	13
14	14	14
15	15	15
16	16	16
17	17	17
18	18	18
19	19	19
20	20	20
21	21	21
22	22	22
23	23	23
24	24	24
25	25	25
26	26	26
27	27	27
28	28	28
29	29	29
30	30	30
31	31	31
32	32	32
33	33	33
34	34	34
35	35	35
36	36	36
37	37	37
38	38	38
39	39	39
40	40	40
41	41	41
42	42	42
43	43	43
44	44	44
45	45	45
46	46	46
47	47	47
48	48	48
49	49	49
50	50	50
51	51	51
52	52	52
53	53	53
54	54	54
55	55	55
56	56	56
57	57	57
58	58	58
59	59	59
60	60	60
61	61	61
62	62	62
\.


--
-- Data for Name: zkapp_permissions; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_permissions (id, edit_state, send, receive, access, set_delegate, set_permissions, set_verification_key_auth, set_verification_key_txn_version, set_zkapp_uri, edit_action_state, set_token_symbol, increment_nonce, set_voting_for, set_timing) FROM stdin;
1	signature	signature	none	none	signature	signature	signature	4	signature	signature	signature	signature	signature	signature
\.


--
-- Data for Name: zkapp_states; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_states (id, element0, element1, element2, element3, element4, element5, element6, element7, element8, element9, element10, element11, element12, element13, element14, element15, element16, element17, element18, element19, element20, element21, element22, element23, element24, element25, element26, element27, element28, element29, element30, element31) FROM stdin;
\.


--
-- Data for Name: zkapp_states_nullable; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_states_nullable (id, element0, element1, element2, element3, element4, element5, element6, element7, element8, element9, element10, element11, element12, element13, element14, element15, element16, element17, element18, element19, element20, element21, element22, element23, element24, element25, element26, element27, element28, element29, element30, element31) FROM stdin;
1	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
2	1	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
3	2	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
4	3	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
5	4	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
6	5	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
7	6	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
8	7	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
9	8	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
10	9	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
11	10	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
12	11	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
13	12	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
14	13	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
15	14	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
16	15	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
17	16	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
18	17	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
19	18	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
20	19	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
21	20	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
22	21	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
23	22	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
24	23	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
25	24	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
26	25	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
27	26	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
28	27	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
29	28	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
30	29	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
31	30	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
32	31	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
33	32	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
34	33	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
35	34	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
36	35	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
37	36	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
38	37	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
39	38	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
40	39	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
41	40	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
42	41	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
43	42	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
44	43	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
45	44	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
46	45	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
47	46	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
48	47	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
49	48	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
50	49	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
51	50	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
52	51	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
53	52	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
54	53	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
55	54	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
56	55	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
57	56	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
58	57	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
59	58	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
60	59	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
61	60	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
62	61	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
63	62	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N	\N
\.


--
-- Data for Name: zkapp_timing_info; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_timing_info (id, initial_minimum_balance, cliff_time, cliff_amount, vesting_period, vesting_increment) FROM stdin;
\.


--
-- Data for Name: zkapp_token_id_bounds; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_token_id_bounds (id, token_id_lower_bound, token_id_upper_bound) FROM stdin;
\.


--
-- Data for Name: zkapp_updates; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_updates (id, app_state_id, delegate_id, verification_key_id, permissions_id, zkapp_uri_id, token_symbol_id, timing_id, voting_for_id) FROM stdin;
1	1	\N	\N	\N	\N	\N	\N	\N
2	1	\N	1	1	\N	\N	\N	\N
3	2	\N	\N	\N	\N	\N	\N	\N
4	3	\N	\N	\N	\N	\N	\N	\N
5	4	\N	\N	\N	\N	\N	\N	\N
6	5	\N	\N	\N	\N	\N	\N	\N
7	6	\N	\N	\N	\N	\N	\N	\N
8	7	\N	\N	\N	\N	\N	\N	\N
9	8	\N	\N	\N	\N	\N	\N	\N
10	9	\N	\N	\N	\N	\N	\N	\N
11	10	\N	\N	\N	\N	\N	\N	\N
12	11	\N	\N	\N	\N	\N	\N	\N
13	12	\N	\N	\N	\N	\N	\N	\N
14	13	\N	\N	\N	\N	\N	\N	\N
15	14	\N	\N	\N	\N	\N	\N	\N
16	15	\N	\N	\N	\N	\N	\N	\N
17	16	\N	\N	\N	\N	\N	\N	\N
18	17	\N	\N	\N	\N	\N	\N	\N
19	18	\N	\N	\N	\N	\N	\N	\N
20	19	\N	\N	\N	\N	\N	\N	\N
21	20	\N	\N	\N	\N	\N	\N	\N
22	21	\N	\N	\N	\N	\N	\N	\N
23	22	\N	\N	\N	\N	\N	\N	\N
24	23	\N	\N	\N	\N	\N	\N	\N
25	24	\N	\N	\N	\N	\N	\N	\N
26	25	\N	\N	\N	\N	\N	\N	\N
27	26	\N	\N	\N	\N	\N	\N	\N
28	27	\N	\N	\N	\N	\N	\N	\N
29	28	\N	\N	\N	\N	\N	\N	\N
30	29	\N	\N	\N	\N	\N	\N	\N
31	30	\N	\N	\N	\N	\N	\N	\N
32	31	\N	\N	\N	\N	\N	\N	\N
33	32	\N	\N	\N	\N	\N	\N	\N
34	33	\N	\N	\N	\N	\N	\N	\N
35	34	\N	\N	\N	\N	\N	\N	\N
36	35	\N	\N	\N	\N	\N	\N	\N
37	36	\N	\N	\N	\N	\N	\N	\N
38	37	\N	\N	\N	\N	\N	\N	\N
39	38	\N	\N	\N	\N	\N	\N	\N
40	39	\N	\N	\N	\N	\N	\N	\N
41	40	\N	\N	\N	\N	\N	\N	\N
42	41	\N	\N	\N	\N	\N	\N	\N
43	42	\N	\N	\N	\N	\N	\N	\N
44	43	\N	\N	\N	\N	\N	\N	\N
45	44	\N	\N	\N	\N	\N	\N	\N
46	45	\N	\N	\N	\N	\N	\N	\N
47	46	\N	\N	\N	\N	\N	\N	\N
48	47	\N	\N	\N	\N	\N	\N	\N
49	48	\N	\N	\N	\N	\N	\N	\N
50	49	\N	\N	\N	\N	\N	\N	\N
51	50	\N	\N	\N	\N	\N	\N	\N
52	51	\N	\N	\N	\N	\N	\N	\N
53	52	\N	\N	\N	\N	\N	\N	\N
54	53	\N	\N	\N	\N	\N	\N	\N
55	54	\N	\N	\N	\N	\N	\N	\N
56	55	\N	\N	\N	\N	\N	\N	\N
57	56	\N	\N	\N	\N	\N	\N	\N
58	57	\N	\N	\N	\N	\N	\N	\N
59	58	\N	\N	\N	\N	\N	\N	\N
60	59	\N	\N	\N	\N	\N	\N	\N
61	60	\N	\N	\N	\N	\N	\N	\N
62	61	\N	\N	\N	\N	\N	\N	\N
63	62	\N	\N	\N	\N	\N	\N	\N
64	63	\N	\N	\N	\N	\N	\N	\N
\.


--
-- Data for Name: zkapp_uris; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_uris (id, value) FROM stdin;
\.


--
-- Data for Name: zkapp_verification_key_hashes; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_verification_key_hashes (id, value) FROM stdin;
1	330109536550383627416201330124291596191867681867265169258470531313815097966
\.


--
-- Data for Name: zkapp_verification_keys; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.zkapp_verification_keys (id, verification_key, hash_id) FROM stdin;
1	AACcenc1yLdGBm4xtUN1dpModROI0zovuy5rz2a94vfdBgG1C75BqviU4vw6JUYqODF8n9ivtfeU5s9PcpEGIP0htil2mfx8v2DB5RuNQ7VxJWkha0TSnJJsOl0FxhjldBbOY3tUZzZxHpPhHOKHz/ZAXRYFIsf2x+7boXC0iPurEX9VcnaJIq+YxxmnSfeYYxHkjxO9lrDBqjXzd5AHMnYyjTPC69B+5In7AOGS6R+A/g3/aR/MKDa4eDVrnsF9Oy/Ay8ahic2sSAZvtn08MdRyk/jm2cLlJbeAAad6Xyz/H9l7JrkbVwDMMPxvHVHs27tNoJCzIlrRzB7pg3ju9aQOu4h3thDr+WSgFQWKvcRPeL7f3TFjIr8WZ2457RgMcTwXwORKbqJCcyKVNOE+FlNwVkOKER+WIpC0OlgGuayPFwQQkbb91jaRlJvahfwkbF2+AJmDnavmNpop9T+/Xak1adXIrsRPeOjC+qIKxIbGimoMOoYzYlevKA80LnJ7HC0IxR+yNLvoSYxDDPNRD+OCCxk5lM2h8IDUiCNWH4FZNJ+doiigKjyZlu/xZ7jHcX7qibu/32KFTX85DPSkQM8dABl309Ne9XzDAjA7rvef7vicw7KNgt56kWcEUki0o3M1yfbB8UxOSuOP07pw5+vrNHINMmJAuEKtNPwa5HvXBA4KR89XcqLS/NP7lwCEej/L8q8R7sKGMCXmgFYluWH4JBSPDgvMxScfjFS33oBNb7po8cLnAORzohXoYTSgztklD0mKn6EegLbkLtwwr9ObsLz3m7fp/3wkNWFRkY5xzSZN1VybbQbmpyQNCpxd/kdDsvlszqlowkyC8HnKbhnvE0Mrz3ZIk4vSs/UGBSXAoESFCFCPcTq11TCOhE5rumMJErv5LusDHJgrBtQUMibLU9A1YbF7SPDAR2QZd0yx3wZoHstfG3lbbtZcnaUabgu8tRdZiwRfX+rV+EBDCClOIpZn5V2SIpPpehhCpEBgDKUT0y2dgMO53Wc7OBDUFfkNX+JGhhD4fuA7IGFdIdthrwcbckBm0CBsRcVLlp+qlQ7a7ryGkxT8Bm3kEjVuRCYk6CbAfdT5lbKbQ7xYK4E2PfzQ2lMDwwuxRP+K2iQgP8UoGIBiUYI0lRvphhDkbCweEg0Owjz1pTUF/uiiMyVPsAyeoyh5fvmUgaNBkf5Hjh0xOGUbSHzawovjubcH7qWjIZoghZJ16QB1c0ryiAfHB48OHhs2p/JZWz8Dp7kfcPkeg2Of2NbupJlNVMLIH4IGWaPAscBRkZ+F4oLqOhJ5as7fAzzU8PQdeZi0YgssGDJVmNEHP61I16KZNcxQqR0EUVwhyMmYmpVjvtfhHi/6IxY/aPPEtcmsYEuy/JUaIuM0ZvnPNyB2E2Ckec+wJmooYjWXxYrXimjXWgv3IUGOiLDuQ0uGmrG5Bk+gyhZ5bhlVmlVsP8zA+xuHylyiww/Lercce7cq0YA5PtYS3ge9IDYwXckBUXb5ikD3alrrv5mvMu6itB7ix2f8lbiF9Fkmc4Bk2ycIWXJDCuBN+2sTFqzUeoT6xY8XWaOcnDvqOgSm/CCSv38umiOE2jEpsKYxhRc6W70UJkrzd3hr2DiSF1I2B+krpUVK1GeOdCLC5sl7YPzk+pF8183uI9wse6UTlqIiroKqsggzLBy/IjAfxS0BxFy5zywXqp+NogFkoTEJmR5MaqOkPfap+OsD1lGScY6+X4WW/HqCWrmA3ZTqDGngQMTGXLCtl6IS/cQpihS1NRbNqOtKTaCB9COQu0oz6RivBlywuaj3MKUdmbQ2gVDj+SGQItCNaXawyPSBjB9VT+68SoJVySQsYPCuEZCb0V/40n/a7RAbyrnNjP+2HwD7p27Pl1RSzqq35xiPdnycD1UeEPLpx/ON65mYCkn+KLQZmkqPio+vA2KmJngWTx+ol4rVFimGm76VT0xCFDsu2K0YX0yoLNH4u2XfmT9NR8gGfkVRCnnNjlbgHQmEwC75+GmEJ5DjD3d+s6IXTQ60MHvxbTHHlnfmPbgKn2SAI0uVoewKC9GyK6dSaboLw3C48jl0E2kyc+7umhCk3kEeWmt//GSjRNhoq+B+mynXiOtgFs/Am2v1TBjSb+6tcijsf5tFJmeGxlCjJnTdNWBkSHpMoo6OFkkpA6/FBAUHLSM7Yv8oYyd0GtwF5cCwQ6aRTbl9oG/mUn5Q92OnDMQcUjpgEho0Dcp2OqZyyxqQSPrbIIZZQrS2HkxBgjcfcSTuSHo7ONqlRjLUpO5yS95VLGXBLLHuCiIMGT+DW6DoJRtRIS+JieVWBoX0YsWgYInXrVlWUv6gDng5AyVFkUIFwZk7/3mVAgvXO83ArVKA4S747jT60w5bgV4Jy55slDM=	1
\.


--
-- Name: account_identifiers_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.account_identifiers_id_seq', 9, true);


--
-- Name: blocks_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.blocks_id_seq', 35, true);


--
-- Name: epoch_data_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.epoch_data_id_seq', 36, true);


--
-- Name: internal_commands_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.internal_commands_id_seq', 21, true);


--
-- Name: protocol_versions_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.protocol_versions_id_seq', 2, true);


--
-- Name: public_keys_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.public_keys_id_seq', 9, true);


--
-- Name: snarked_ledger_hashes_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.snarked_ledger_hashes_id_seq', 1, true);


--
-- Name: timing_info_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.timing_info_id_seq', 8, true);


--
-- Name: token_symbols_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.token_symbols_id_seq', 1, true);


--
-- Name: tokens_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.tokens_id_seq', 1, true);


--
-- Name: user_commands_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.user_commands_id_seq', 64, true);


--
-- Name: voting_for_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.voting_for_id_seq', 1, true);


--
-- Name: zkapp_account_precondition_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_account_precondition_id_seq', 63, true);


--
-- Name: zkapp_account_update_body_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_account_update_body_id_seq', 127, true);


--
-- Name: zkapp_account_update_failures_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_account_update_failures_id_seq', 4, true);


--
-- Name: zkapp_account_update_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_account_update_id_seq', 127, true);


--
-- Name: zkapp_accounts_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_accounts_id_seq', 1, false);


--
-- Name: zkapp_action_states_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_action_states_id_seq', 1, false);


--
-- Name: zkapp_amount_bounds_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_amount_bounds_id_seq', 1, false);


--
-- Name: zkapp_balance_bounds_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_balance_bounds_id_seq', 1, false);


--
-- Name: zkapp_commands_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_commands_id_seq', 125, true);


--
-- Name: zkapp_epoch_data_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_epoch_data_id_seq', 1, true);


--
-- Name: zkapp_epoch_ledger_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_epoch_ledger_id_seq', 1, true);


--
-- Name: zkapp_events_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_events_id_seq', 1, false);


--
-- Name: zkapp_fee_payer_body_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_fee_payer_body_id_seq', 125, true);


--
-- Name: zkapp_field_array_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_field_array_id_seq', 1, false);


--
-- Name: zkapp_field_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_field_id_seq', 62, true);


--
-- Name: zkapp_global_slot_bounds_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_global_slot_bounds_id_seq', 1, false);


--
-- Name: zkapp_length_bounds_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_length_bounds_id_seq', 1, false);


--
-- Name: zkapp_network_precondition_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_network_precondition_id_seq', 1, true);


--
-- Name: zkapp_nonce_bounds_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_nonce_bounds_id_seq', 62, true);


--
-- Name: zkapp_permissions_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_permissions_id_seq', 1, true);


--
-- Name: zkapp_states_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_states_id_seq', 1, false);


--
-- Name: zkapp_states_nullable_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_states_nullable_id_seq', 63, true);


--
-- Name: zkapp_timing_info_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_timing_info_id_seq', 1, false);


--
-- Name: zkapp_token_id_bounds_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_token_id_bounds_id_seq', 1, false);


--
-- Name: zkapp_updates_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_updates_id_seq', 64, true);


--
-- Name: zkapp_uris_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_uris_id_seq', 1, false);


--
-- Name: zkapp_verification_key_hashes_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_verification_key_hashes_id_seq', 1, true);


--
-- Name: zkapp_verification_keys_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.zkapp_verification_keys_id_seq', 1, true);


--
-- Name: account_identifiers account_identifiers_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.account_identifiers
    ADD CONSTRAINT account_identifiers_pkey PRIMARY KEY (id);


--
-- Name: account_identifiers account_identifiers_public_key_id_token_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.account_identifiers
    ADD CONSTRAINT account_identifiers_public_key_id_token_id_key UNIQUE (public_key_id, token_id);


--
-- Name: accounts_accessed accounts_accessed_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_pkey PRIMARY KEY (block_id, account_identifier_id);


--
-- Name: accounts_created accounts_created_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_created
    ADD CONSTRAINT accounts_created_pkey PRIMARY KEY (block_id, account_identifier_id);


--
-- Name: blocks_internal_commands blocks_internal_commands_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_internal_commands
    ADD CONSTRAINT blocks_internal_commands_pkey PRIMARY KEY (block_id, internal_command_id, sequence_no, secondary_sequence_no);


--
-- Name: blocks blocks_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_pkey PRIMARY KEY (id);


--
-- Name: blocks blocks_state_hash_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_state_hash_key UNIQUE (state_hash);


--
-- Name: blocks_user_commands blocks_user_commands_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_user_commands
    ADD CONSTRAINT blocks_user_commands_pkey PRIMARY KEY (block_id, user_command_id, sequence_no);


--
-- Name: blocks_zkapp_commands blocks_zkapp_commands_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_zkapp_commands
    ADD CONSTRAINT blocks_zkapp_commands_pkey PRIMARY KEY (block_id, zkapp_command_id, sequence_no);


--
-- Name: epoch_data epoch_data_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.epoch_data
    ADD CONSTRAINT epoch_data_pkey PRIMARY KEY (id);


--
-- Name: epoch_data epoch_data_seed_ledger_hash_id_total_currency_start_checkpo_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.epoch_data
    ADD CONSTRAINT epoch_data_seed_ledger_hash_id_total_currency_start_checkpo_key UNIQUE (seed, ledger_hash_id, total_currency, start_checkpoint, lock_checkpoint, epoch_length);


--
-- Name: genesis_accounts genesis_accounts_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.genesis_accounts
    ADD CONSTRAINT genesis_accounts_pkey PRIMARY KEY (public_key, token, genesis_height);


--
-- Name: internal_commands internal_commands_hash_command_type_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.internal_commands
    ADD CONSTRAINT internal_commands_hash_command_type_key UNIQUE (hash, command_type);


--
-- Name: internal_commands internal_commands_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.internal_commands
    ADD CONSTRAINT internal_commands_pkey PRIMARY KEY (id);


--
-- Name: protocol_versions protocol_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.protocol_versions
    ADD CONSTRAINT protocol_versions_pkey PRIMARY KEY (id);


--
-- Name: protocol_versions protocol_versions_transaction_network_patch_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.protocol_versions
    ADD CONSTRAINT protocol_versions_transaction_network_patch_key UNIQUE (transaction, network, patch);


--
-- Name: public_keys public_keys_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.public_keys
    ADD CONSTRAINT public_keys_pkey PRIMARY KEY (id);


--
-- Name: public_keys public_keys_value_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.public_keys
    ADD CONSTRAINT public_keys_value_key UNIQUE (value);


--
-- Name: snarked_ledger_hashes snarked_ledger_hashes_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.snarked_ledger_hashes
    ADD CONSTRAINT snarked_ledger_hashes_pkey PRIMARY KEY (id);


--
-- Name: snarked_ledger_hashes snarked_ledger_hashes_value_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.snarked_ledger_hashes
    ADD CONSTRAINT snarked_ledger_hashes_value_key UNIQUE (value);


--
-- Name: timing_info timing_info_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.timing_info
    ADD CONSTRAINT timing_info_pkey PRIMARY KEY (id);


--
-- Name: token_symbols token_symbols_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.token_symbols
    ADD CONSTRAINT token_symbols_pkey PRIMARY KEY (id);


--
-- Name: tokens tokens_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tokens
    ADD CONSTRAINT tokens_pkey PRIMARY KEY (id);


--
-- Name: tokens tokens_value_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tokens
    ADD CONSTRAINT tokens_value_key UNIQUE (value);


--
-- Name: user_commands user_commands_hash_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_commands
    ADD CONSTRAINT user_commands_hash_key UNIQUE (hash);


--
-- Name: user_commands user_commands_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_commands
    ADD CONSTRAINT user_commands_pkey PRIMARY KEY (id);


--
-- Name: voting_for voting_for_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.voting_for
    ADD CONSTRAINT voting_for_pkey PRIMARY KEY (id);


--
-- Name: zkapp_account_precondition zkapp_account_precondition_balance_id_receipt_chain_hash_de_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition
    ADD CONSTRAINT zkapp_account_precondition_balance_id_receipt_chain_hash_de_key UNIQUE (balance_id, receipt_chain_hash, delegate_id, state_id, action_state_id, proved_state, is_new, nonce_id);


--
-- Name: zkapp_account_precondition zkapp_account_precondition_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition
    ADD CONSTRAINT zkapp_account_precondition_pkey PRIMARY KEY (id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_pkey PRIMARY KEY (id);


--
-- Name: zkapp_account_update_failures zkapp_account_update_failures_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_failures
    ADD CONSTRAINT zkapp_account_update_failures_pkey PRIMARY KEY (id);


--
-- Name: zkapp_account_update zkapp_account_update_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update
    ADD CONSTRAINT zkapp_account_update_pkey PRIMARY KEY (id);


--
-- Name: zkapp_accounts zkapp_accounts_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_accounts
    ADD CONSTRAINT zkapp_accounts_pkey PRIMARY KEY (id);


--
-- Name: zkapp_action_states zkapp_action_states_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_action_states
    ADD CONSTRAINT zkapp_action_states_pkey PRIMARY KEY (id);


--
-- Name: zkapp_amount_bounds zkapp_amount_bounds_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_amount_bounds
    ADD CONSTRAINT zkapp_amount_bounds_pkey PRIMARY KEY (id);


--
-- Name: zkapp_balance_bounds zkapp_balance_bounds_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_balance_bounds
    ADD CONSTRAINT zkapp_balance_bounds_pkey PRIMARY KEY (id);


--
-- Name: zkapp_commands zkapp_commands_hash_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_commands
    ADD CONSTRAINT zkapp_commands_hash_key UNIQUE (hash);


--
-- Name: zkapp_commands zkapp_commands_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_commands
    ADD CONSTRAINT zkapp_commands_pkey PRIMARY KEY (id);


--
-- Name: zkapp_epoch_data zkapp_epoch_data_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_data
    ADD CONSTRAINT zkapp_epoch_data_pkey PRIMARY KEY (id);


--
-- Name: zkapp_epoch_ledger zkapp_epoch_ledger_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_ledger
    ADD CONSTRAINT zkapp_epoch_ledger_pkey PRIMARY KEY (id);


--
-- Name: zkapp_events zkapp_events_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_events
    ADD CONSTRAINT zkapp_events_pkey PRIMARY KEY (id);


--
-- Name: zkapp_fee_payer_body zkapp_fee_payer_body_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_fee_payer_body
    ADD CONSTRAINT zkapp_fee_payer_body_pkey PRIMARY KEY (id);


--
-- Name: zkapp_field_array zkapp_field_array_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_field_array
    ADD CONSTRAINT zkapp_field_array_pkey PRIMARY KEY (id);


--
-- Name: zkapp_field zkapp_field_field_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_field
    ADD CONSTRAINT zkapp_field_field_key UNIQUE (field);


--
-- Name: zkapp_field zkapp_field_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_field
    ADD CONSTRAINT zkapp_field_pkey PRIMARY KEY (id);


--
-- Name: zkapp_global_slot_bounds zkapp_global_slot_bounds_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_global_slot_bounds
    ADD CONSTRAINT zkapp_global_slot_bounds_pkey PRIMARY KEY (id);


--
-- Name: zkapp_length_bounds zkapp_length_bounds_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_length_bounds
    ADD CONSTRAINT zkapp_length_bounds_pkey PRIMARY KEY (id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_pkey PRIMARY KEY (id);


--
-- Name: zkapp_nonce_bounds zkapp_nonce_bounds_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_nonce_bounds
    ADD CONSTRAINT zkapp_nonce_bounds_pkey PRIMARY KEY (id);


--
-- Name: zkapp_permissions zkapp_permissions_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_permissions
    ADD CONSTRAINT zkapp_permissions_pkey PRIMARY KEY (id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_pkey PRIMARY KEY (id);


--
-- Name: zkapp_states zkapp_states_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_pkey PRIMARY KEY (id);


--
-- Name: zkapp_timing_info zkapp_timing_info_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_timing_info
    ADD CONSTRAINT zkapp_timing_info_pkey PRIMARY KEY (id);


--
-- Name: zkapp_token_id_bounds zkapp_token_id_bounds_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_token_id_bounds
    ADD CONSTRAINT zkapp_token_id_bounds_pkey PRIMARY KEY (id);


--
-- Name: zkapp_updates zkapp_updates_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_pkey PRIMARY KEY (id);


--
-- Name: zkapp_uris zkapp_uris_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_uris
    ADD CONSTRAINT zkapp_uris_pkey PRIMARY KEY (id);


--
-- Name: zkapp_uris zkapp_uris_value_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_uris
    ADD CONSTRAINT zkapp_uris_value_key UNIQUE (value);


--
-- Name: zkapp_verification_key_hashes zkapp_verification_key_hashes_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_key_hashes
    ADD CONSTRAINT zkapp_verification_key_hashes_pkey PRIMARY KEY (id);


--
-- Name: zkapp_verification_key_hashes zkapp_verification_key_hashes_value_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_key_hashes
    ADD CONSTRAINT zkapp_verification_key_hashes_value_key UNIQUE (value);


--
-- Name: zkapp_verification_keys zkapp_verification_keys_hash_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_keys
    ADD CONSTRAINT zkapp_verification_keys_hash_id_key UNIQUE (hash_id);


--
-- Name: zkapp_verification_keys zkapp_verification_keys_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_keys
    ADD CONSTRAINT zkapp_verification_keys_pkey PRIMARY KEY (id);


--
-- Name: zkapp_verification_keys zkapp_verification_keys_verification_key_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_keys
    ADD CONSTRAINT zkapp_verification_keys_verification_key_key UNIQUE (verification_key);


--
-- Name: idx_accounts_accessed_block_account_identifier_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_accounts_accessed_block_account_identifier_id ON public.accounts_accessed USING btree (account_identifier_id);


--
-- Name: idx_accounts_accessed_block_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_accounts_accessed_block_id ON public.accounts_accessed USING btree (block_id);


--
-- Name: idx_accounts_created_block_account_identifier_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_accounts_created_block_account_identifier_id ON public.accounts_created USING btree (account_identifier_id);


--
-- Name: idx_accounts_created_block_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_accounts_created_block_id ON public.accounts_created USING btree (block_id);


--
-- Name: idx_blocks_creator_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_creator_id ON public.blocks USING btree (creator_id);


--
-- Name: idx_blocks_height; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_height ON public.blocks USING btree (height);


--
-- Name: idx_blocks_internal_commands_block_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_internal_commands_block_id ON public.blocks_internal_commands USING btree (block_id);


--
-- Name: idx_blocks_internal_commands_internal_command_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_internal_commands_internal_command_id ON public.blocks_internal_commands USING btree (internal_command_id);


--
-- Name: idx_blocks_internal_commands_secondary_sequence_no; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_internal_commands_secondary_sequence_no ON public.blocks_internal_commands USING btree (secondary_sequence_no);


--
-- Name: idx_blocks_internal_commands_sequence_no; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_internal_commands_sequence_no ON public.blocks_internal_commands USING btree (sequence_no);


--
-- Name: idx_blocks_parent_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_parent_id ON public.blocks USING btree (parent_id);


--
-- Name: idx_blocks_user_commands_block_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_user_commands_block_id ON public.blocks_user_commands USING btree (block_id);


--
-- Name: idx_blocks_user_commands_sequence_no; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_user_commands_sequence_no ON public.blocks_user_commands USING btree (sequence_no);


--
-- Name: idx_blocks_user_commands_user_command_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_user_commands_user_command_id ON public.blocks_user_commands USING btree (user_command_id);


--
-- Name: idx_blocks_zkapp_commands_block_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_zkapp_commands_block_id ON public.blocks_zkapp_commands USING btree (block_id);


--
-- Name: idx_blocks_zkapp_commands_sequence_no; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_zkapp_commands_sequence_no ON public.blocks_zkapp_commands USING btree (sequence_no);


--
-- Name: idx_blocks_zkapp_commands_zkapp_command_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_blocks_zkapp_commands_zkapp_command_id ON public.blocks_zkapp_commands USING btree (zkapp_command_id);


--
-- Name: idx_chain_status; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_chain_status ON public.blocks USING btree (chain_status);


--
-- Name: idx_token_symbols_value; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_token_symbols_value ON public.token_symbols USING btree (value);


--
-- Name: idx_user_commands_fee_payer_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_user_commands_fee_payer_id ON public.user_commands USING btree (fee_payer_id);


--
-- Name: idx_user_commands_receiver_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_user_commands_receiver_id ON public.user_commands USING btree (receiver_id);


--
-- Name: idx_user_commands_source_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_user_commands_source_id ON public.user_commands USING btree (source_id);


--
-- Name: idx_voting_for_value; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_voting_for_value ON public.voting_for USING btree (value);


--
-- Name: account_identifiers account_identifiers_public_key_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.account_identifiers
    ADD CONSTRAINT account_identifiers_public_key_id_fkey FOREIGN KEY (public_key_id) REFERENCES public.public_keys(id) ON DELETE CASCADE;


--
-- Name: account_identifiers account_identifiers_token_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.account_identifiers
    ADD CONSTRAINT account_identifiers_token_id_fkey FOREIGN KEY (token_id) REFERENCES public.tokens(id) ON DELETE CASCADE;


--
-- Name: accounts_accessed accounts_accessed_account_identifier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_account_identifier_id_fkey FOREIGN KEY (account_identifier_id) REFERENCES public.account_identifiers(id);


--
-- Name: accounts_accessed accounts_accessed_block_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_block_id_fkey FOREIGN KEY (block_id) REFERENCES public.blocks(id);


--
-- Name: accounts_accessed accounts_accessed_delegate_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_delegate_id_fkey FOREIGN KEY (delegate_id) REFERENCES public.public_keys(id);


--
-- Name: accounts_accessed accounts_accessed_permissions_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_permissions_id_fkey FOREIGN KEY (permissions_id) REFERENCES public.zkapp_permissions(id);


--
-- Name: accounts_accessed accounts_accessed_timing_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_timing_id_fkey FOREIGN KEY (timing_id) REFERENCES public.timing_info(id);


--
-- Name: accounts_accessed accounts_accessed_token_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_token_symbol_id_fkey FOREIGN KEY (token_symbol_id) REFERENCES public.token_symbols(id);


--
-- Name: accounts_accessed accounts_accessed_voting_for_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_voting_for_id_fkey FOREIGN KEY (voting_for_id) REFERENCES public.voting_for(id);


--
-- Name: accounts_accessed accounts_accessed_zkapp_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_accessed
    ADD CONSTRAINT accounts_accessed_zkapp_id_fkey FOREIGN KEY (zkapp_id) REFERENCES public.zkapp_accounts(id);


--
-- Name: accounts_created accounts_created_account_identifier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_created
    ADD CONSTRAINT accounts_created_account_identifier_id_fkey FOREIGN KEY (account_identifier_id) REFERENCES public.account_identifiers(id);


--
-- Name: accounts_created accounts_created_block_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.accounts_created
    ADD CONSTRAINT accounts_created_block_id_fkey FOREIGN KEY (block_id) REFERENCES public.blocks(id);


--
-- Name: blocks blocks_block_winner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_block_winner_id_fkey FOREIGN KEY (block_winner_id) REFERENCES public.public_keys(id);


--
-- Name: blocks blocks_creator_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_creator_id_fkey FOREIGN KEY (creator_id) REFERENCES public.public_keys(id);


--
-- Name: blocks_internal_commands blocks_internal_commands_block_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_internal_commands
    ADD CONSTRAINT blocks_internal_commands_block_id_fkey FOREIGN KEY (block_id) REFERENCES public.blocks(id) ON DELETE CASCADE;


--
-- Name: blocks_internal_commands blocks_internal_commands_internal_command_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_internal_commands
    ADD CONSTRAINT blocks_internal_commands_internal_command_id_fkey FOREIGN KEY (internal_command_id) REFERENCES public.internal_commands(id) ON DELETE CASCADE;


--
-- Name: blocks blocks_next_epoch_data_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_next_epoch_data_id_fkey FOREIGN KEY (next_epoch_data_id) REFERENCES public.epoch_data(id);


--
-- Name: blocks blocks_parent_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.blocks(id);


--
-- Name: blocks blocks_proposed_protocol_version_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_proposed_protocol_version_id_fkey FOREIGN KEY (proposed_protocol_version_id) REFERENCES public.protocol_versions(id);


--
-- Name: blocks blocks_protocol_version_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_protocol_version_id_fkey FOREIGN KEY (protocol_version_id) REFERENCES public.protocol_versions(id);


--
-- Name: blocks blocks_snarked_ledger_hash_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_snarked_ledger_hash_id_fkey FOREIGN KEY (snarked_ledger_hash_id) REFERENCES public.snarked_ledger_hashes(id);


--
-- Name: blocks blocks_staking_epoch_data_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks
    ADD CONSTRAINT blocks_staking_epoch_data_id_fkey FOREIGN KEY (staking_epoch_data_id) REFERENCES public.epoch_data(id);


--
-- Name: blocks_user_commands blocks_user_commands_block_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_user_commands
    ADD CONSTRAINT blocks_user_commands_block_id_fkey FOREIGN KEY (block_id) REFERENCES public.blocks(id) ON DELETE CASCADE;


--
-- Name: blocks_user_commands blocks_user_commands_user_command_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_user_commands
    ADD CONSTRAINT blocks_user_commands_user_command_id_fkey FOREIGN KEY (user_command_id) REFERENCES public.user_commands(id) ON DELETE CASCADE;


--
-- Name: blocks_zkapp_commands blocks_zkapp_commands_block_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_zkapp_commands
    ADD CONSTRAINT blocks_zkapp_commands_block_id_fkey FOREIGN KEY (block_id) REFERENCES public.blocks(id) ON DELETE CASCADE;


--
-- Name: blocks_zkapp_commands blocks_zkapp_commands_zkapp_command_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.blocks_zkapp_commands
    ADD CONSTRAINT blocks_zkapp_commands_zkapp_command_id_fkey FOREIGN KEY (zkapp_command_id) REFERENCES public.zkapp_commands(id) ON DELETE CASCADE;


--
-- Name: epoch_data epoch_data_ledger_hash_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.epoch_data
    ADD CONSTRAINT epoch_data_ledger_hash_id_fkey FOREIGN KEY (ledger_hash_id) REFERENCES public.snarked_ledger_hashes(id);


--
-- Name: internal_commands internal_commands_receiver_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.internal_commands
    ADD CONSTRAINT internal_commands_receiver_id_fkey FOREIGN KEY (receiver_id) REFERENCES public.public_keys(id);


--
-- Name: timing_info timing_info_account_identifier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.timing_info
    ADD CONSTRAINT timing_info_account_identifier_id_fkey FOREIGN KEY (account_identifier_id) REFERENCES public.account_identifiers(id);


--
-- Name: tokens tokens_owner_public_key_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tokens
    ADD CONSTRAINT tokens_owner_public_key_id_fkey FOREIGN KEY (owner_public_key_id) REFERENCES public.public_keys(id) ON DELETE CASCADE;


--
-- Name: tokens tokens_owner_token_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.tokens
    ADD CONSTRAINT tokens_owner_token_id_fkey FOREIGN KEY (owner_token_id) REFERENCES public.tokens(id);


--
-- Name: user_commands user_commands_fee_payer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_commands
    ADD CONSTRAINT user_commands_fee_payer_id_fkey FOREIGN KEY (fee_payer_id) REFERENCES public.public_keys(id);


--
-- Name: user_commands user_commands_receiver_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_commands
    ADD CONSTRAINT user_commands_receiver_id_fkey FOREIGN KEY (receiver_id) REFERENCES public.public_keys(id);


--
-- Name: user_commands user_commands_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_commands
    ADD CONSTRAINT user_commands_source_id_fkey FOREIGN KEY (source_id) REFERENCES public.public_keys(id);


--
-- Name: zkapp_account_precondition zkapp_account_precondition_action_state_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition
    ADD CONSTRAINT zkapp_account_precondition_action_state_id_fkey FOREIGN KEY (action_state_id) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_account_precondition zkapp_account_precondition_balance_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition
    ADD CONSTRAINT zkapp_account_precondition_balance_id_fkey FOREIGN KEY (balance_id) REFERENCES public.zkapp_balance_bounds(id);


--
-- Name: zkapp_account_precondition zkapp_account_precondition_delegate_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition
    ADD CONSTRAINT zkapp_account_precondition_delegate_id_fkey FOREIGN KEY (delegate_id) REFERENCES public.public_keys(id);


--
-- Name: zkapp_account_precondition zkapp_account_precondition_nonce_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition
    ADD CONSTRAINT zkapp_account_precondition_nonce_id_fkey FOREIGN KEY (nonce_id) REFERENCES public.zkapp_nonce_bounds(id);


--
-- Name: zkapp_account_precondition zkapp_account_precondition_state_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_precondition
    ADD CONSTRAINT zkapp_account_precondition_state_id_fkey FOREIGN KEY (state_id) REFERENCES public.zkapp_states_nullable(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_account_identifier_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_account_identifier_id_fkey FOREIGN KEY (account_identifier_id) REFERENCES public.account_identifiers(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_actions_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_actions_id_fkey FOREIGN KEY (actions_id) REFERENCES public.zkapp_events(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_call_data_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_call_data_id_fkey FOREIGN KEY (call_data_id) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_events_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_events_id_fkey FOREIGN KEY (events_id) REFERENCES public.zkapp_events(id);


--
-- Name: zkapp_account_update zkapp_account_update_body_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update
    ADD CONSTRAINT zkapp_account_update_body_id_fkey FOREIGN KEY (body_id) REFERENCES public.zkapp_account_update_body(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_update_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_update_id_fkey FOREIGN KEY (update_id) REFERENCES public.zkapp_updates(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_verification_key_hash_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_verification_key_hash_id_fkey FOREIGN KEY (verification_key_hash_id) REFERENCES public.zkapp_verification_key_hashes(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_zkapp_account_precondition_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_zkapp_account_precondition_id_fkey FOREIGN KEY (zkapp_account_precondition_id) REFERENCES public.zkapp_account_precondition(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_zkapp_network_precondition_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_zkapp_network_precondition_id_fkey FOREIGN KEY (zkapp_network_precondition_id) REFERENCES public.zkapp_network_precondition(id);


--
-- Name: zkapp_account_update_body zkapp_account_update_body_zkapp_valid_while_precondition_i_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_account_update_body
    ADD CONSTRAINT zkapp_account_update_body_zkapp_valid_while_precondition_i_fkey FOREIGN KEY (zkapp_valid_while_precondition_id) REFERENCES public.zkapp_global_slot_bounds(id);


--
-- Name: zkapp_accounts zkapp_accounts_action_state_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_accounts
    ADD CONSTRAINT zkapp_accounts_action_state_id_fkey FOREIGN KEY (action_state_id) REFERENCES public.zkapp_action_states(id);


--
-- Name: zkapp_accounts zkapp_accounts_app_state_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_accounts
    ADD CONSTRAINT zkapp_accounts_app_state_id_fkey FOREIGN KEY (app_state_id) REFERENCES public.zkapp_states(id);


--
-- Name: zkapp_accounts zkapp_accounts_verification_key_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_accounts
    ADD CONSTRAINT zkapp_accounts_verification_key_id_fkey FOREIGN KEY (verification_key_id) REFERENCES public.zkapp_verification_keys(id);


--
-- Name: zkapp_accounts zkapp_accounts_zkapp_uri_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_accounts
    ADD CONSTRAINT zkapp_accounts_zkapp_uri_id_fkey FOREIGN KEY (zkapp_uri_id) REFERENCES public.zkapp_uris(id);


--
-- Name: zkapp_action_states zkapp_action_states_element0_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_action_states
    ADD CONSTRAINT zkapp_action_states_element0_fkey FOREIGN KEY (element0) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_action_states zkapp_action_states_element1_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_action_states
    ADD CONSTRAINT zkapp_action_states_element1_fkey FOREIGN KEY (element1) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_action_states zkapp_action_states_element2_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_action_states
    ADD CONSTRAINT zkapp_action_states_element2_fkey FOREIGN KEY (element2) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_action_states zkapp_action_states_element3_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_action_states
    ADD CONSTRAINT zkapp_action_states_element3_fkey FOREIGN KEY (element3) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_action_states zkapp_action_states_element4_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_action_states
    ADD CONSTRAINT zkapp_action_states_element4_fkey FOREIGN KEY (element4) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_commands zkapp_commands_zkapp_fee_payer_body_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_commands
    ADD CONSTRAINT zkapp_commands_zkapp_fee_payer_body_id_fkey FOREIGN KEY (zkapp_fee_payer_body_id) REFERENCES public.zkapp_fee_payer_body(id);


--
-- Name: zkapp_epoch_data zkapp_epoch_data_epoch_ledger_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_data
    ADD CONSTRAINT zkapp_epoch_data_epoch_ledger_id_fkey FOREIGN KEY (epoch_ledger_id) REFERENCES public.zkapp_epoch_ledger(id);


--
-- Name: zkapp_epoch_data zkapp_epoch_data_epoch_length_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_data
    ADD CONSTRAINT zkapp_epoch_data_epoch_length_id_fkey FOREIGN KEY (epoch_length_id) REFERENCES public.zkapp_length_bounds(id);


--
-- Name: zkapp_epoch_ledger zkapp_epoch_ledger_hash_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_ledger
    ADD CONSTRAINT zkapp_epoch_ledger_hash_id_fkey FOREIGN KEY (hash_id) REFERENCES public.snarked_ledger_hashes(id);


--
-- Name: zkapp_epoch_ledger zkapp_epoch_ledger_total_currency_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_epoch_ledger
    ADD CONSTRAINT zkapp_epoch_ledger_total_currency_id_fkey FOREIGN KEY (total_currency_id) REFERENCES public.zkapp_amount_bounds(id);


--
-- Name: zkapp_fee_payer_body zkapp_fee_payer_body_public_key_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_fee_payer_body
    ADD CONSTRAINT zkapp_fee_payer_body_public_key_id_fkey FOREIGN KEY (public_key_id) REFERENCES public.public_keys(id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_blockchain_length_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_blockchain_length_id_fkey FOREIGN KEY (blockchain_length_id) REFERENCES public.zkapp_length_bounds(id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_global_slot_since_genesis_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_global_slot_since_genesis_fkey FOREIGN KEY (global_slot_since_genesis) REFERENCES public.zkapp_global_slot_bounds(id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_min_window_density_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_min_window_density_id_fkey FOREIGN KEY (min_window_density_id) REFERENCES public.zkapp_length_bounds(id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_next_epoch_data_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_next_epoch_data_id_fkey FOREIGN KEY (next_epoch_data_id) REFERENCES public.zkapp_epoch_data(id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_snarked_ledger_hash_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_snarked_ledger_hash_id_fkey FOREIGN KEY (snarked_ledger_hash_id) REFERENCES public.snarked_ledger_hashes(id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_staking_epoch_data_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_staking_epoch_data_id_fkey FOREIGN KEY (staking_epoch_data_id) REFERENCES public.zkapp_epoch_data(id);


--
-- Name: zkapp_network_precondition zkapp_network_precondition_total_currency_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_network_precondition
    ADD CONSTRAINT zkapp_network_precondition_total_currency_id_fkey FOREIGN KEY (total_currency_id) REFERENCES public.zkapp_amount_bounds(id);


--
-- Name: zkapp_states zkapp_states_element0_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element0_fkey FOREIGN KEY (element0) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element10_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element10_fkey FOREIGN KEY (element10) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element11_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element11_fkey FOREIGN KEY (element11) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element12_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element12_fkey FOREIGN KEY (element12) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element13_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element13_fkey FOREIGN KEY (element13) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element14_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element14_fkey FOREIGN KEY (element14) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element15_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element15_fkey FOREIGN KEY (element15) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element16_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element16_fkey FOREIGN KEY (element16) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element17_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element17_fkey FOREIGN KEY (element17) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element18_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element18_fkey FOREIGN KEY (element18) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element19_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element19_fkey FOREIGN KEY (element19) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element1_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element1_fkey FOREIGN KEY (element1) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element20_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element20_fkey FOREIGN KEY (element20) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element21_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element21_fkey FOREIGN KEY (element21) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element22_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element22_fkey FOREIGN KEY (element22) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element23_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element23_fkey FOREIGN KEY (element23) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element24_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element24_fkey FOREIGN KEY (element24) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element25_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element25_fkey FOREIGN KEY (element25) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element26_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element26_fkey FOREIGN KEY (element26) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element27_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element27_fkey FOREIGN KEY (element27) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element28_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element28_fkey FOREIGN KEY (element28) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element29_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element29_fkey FOREIGN KEY (element29) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element2_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element2_fkey FOREIGN KEY (element2) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element30_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element30_fkey FOREIGN KEY (element30) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element31_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element31_fkey FOREIGN KEY (element31) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element3_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element3_fkey FOREIGN KEY (element3) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element4_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element4_fkey FOREIGN KEY (element4) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element5_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element5_fkey FOREIGN KEY (element5) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element6_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element6_fkey FOREIGN KEY (element6) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element7_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element7_fkey FOREIGN KEY (element7) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element8_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element8_fkey FOREIGN KEY (element8) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states zkapp_states_element9_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states
    ADD CONSTRAINT zkapp_states_element9_fkey FOREIGN KEY (element9) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element0_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element0_fkey FOREIGN KEY (element0) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element10_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element10_fkey FOREIGN KEY (element10) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element11_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element11_fkey FOREIGN KEY (element11) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element12_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element12_fkey FOREIGN KEY (element12) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element13_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element13_fkey FOREIGN KEY (element13) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element14_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element14_fkey FOREIGN KEY (element14) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element15_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element15_fkey FOREIGN KEY (element15) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element16_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element16_fkey FOREIGN KEY (element16) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element17_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element17_fkey FOREIGN KEY (element17) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element18_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element18_fkey FOREIGN KEY (element18) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element19_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element19_fkey FOREIGN KEY (element19) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element1_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element1_fkey FOREIGN KEY (element1) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element20_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element20_fkey FOREIGN KEY (element20) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element21_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element21_fkey FOREIGN KEY (element21) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element22_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element22_fkey FOREIGN KEY (element22) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element23_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element23_fkey FOREIGN KEY (element23) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element24_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element24_fkey FOREIGN KEY (element24) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element25_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element25_fkey FOREIGN KEY (element25) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element26_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element26_fkey FOREIGN KEY (element26) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element27_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element27_fkey FOREIGN KEY (element27) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element28_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element28_fkey FOREIGN KEY (element28) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element29_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element29_fkey FOREIGN KEY (element29) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element2_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element2_fkey FOREIGN KEY (element2) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element30_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element30_fkey FOREIGN KEY (element30) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element31_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element31_fkey FOREIGN KEY (element31) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element3_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element3_fkey FOREIGN KEY (element3) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element4_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element4_fkey FOREIGN KEY (element4) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element5_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element5_fkey FOREIGN KEY (element5) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element6_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element6_fkey FOREIGN KEY (element6) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element7_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element7_fkey FOREIGN KEY (element7) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element8_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element8_fkey FOREIGN KEY (element8) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_states_nullable zkapp_states_nullable_element9_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_states_nullable
    ADD CONSTRAINT zkapp_states_nullable_element9_fkey FOREIGN KEY (element9) REFERENCES public.zkapp_field(id);


--
-- Name: zkapp_updates zkapp_updates_app_state_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_app_state_id_fkey FOREIGN KEY (app_state_id) REFERENCES public.zkapp_states_nullable(id);


--
-- Name: zkapp_updates zkapp_updates_delegate_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_delegate_id_fkey FOREIGN KEY (delegate_id) REFERENCES public.public_keys(id);


--
-- Name: zkapp_updates zkapp_updates_permissions_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_permissions_id_fkey FOREIGN KEY (permissions_id) REFERENCES public.zkapp_permissions(id);


--
-- Name: zkapp_updates zkapp_updates_timing_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_timing_id_fkey FOREIGN KEY (timing_id) REFERENCES public.zkapp_timing_info(id);


--
-- Name: zkapp_updates zkapp_updates_token_symbol_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_token_symbol_id_fkey FOREIGN KEY (token_symbol_id) REFERENCES public.token_symbols(id);


--
-- Name: zkapp_updates zkapp_updates_verification_key_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_verification_key_id_fkey FOREIGN KEY (verification_key_id) REFERENCES public.zkapp_verification_keys(id);


--
-- Name: zkapp_updates zkapp_updates_voting_for_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_voting_for_id_fkey FOREIGN KEY (voting_for_id) REFERENCES public.voting_for(id);


--
-- Name: zkapp_updates zkapp_updates_zkapp_uri_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_updates
    ADD CONSTRAINT zkapp_updates_zkapp_uri_id_fkey FOREIGN KEY (zkapp_uri_id) REFERENCES public.zkapp_uris(id);


--
-- Name: zkapp_verification_keys zkapp_verification_keys_hash_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zkapp_verification_keys
    ADD CONSTRAINT zkapp_verification_keys_hash_id_fkey FOREIGN KEY (hash_id) REFERENCES public.zkapp_verification_key_hashes(id);


--
-- PostgreSQL database dump complete
--

