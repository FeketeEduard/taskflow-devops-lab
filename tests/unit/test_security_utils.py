"""Unit tests: small, fast, no HTTP, no database. They test one function at a time."""

from app.security import TOKEN_PREFIX, generate_token, hash_token


def test_generated_tokens_have_prefix_and_enough_entropy() -> None:
    token = generate_token()
    assert token.startswith(TOKEN_PREFIX)
    # 32 random bytes -> 43 url-safe base64 characters after the prefix
    assert len(token) >= len(TOKEN_PREFIX) + 43


def test_generated_tokens_are_unique() -> None:
    tokens = {generate_token() for _ in range(1000)}
    assert len(tokens) == 1000


def test_hash_is_deterministic_and_not_the_token() -> None:
    token = generate_token()
    assert hash_token(token) == hash_token(token)
    assert hash_token(token) != token
    assert len(hash_token(token)) == 64  # hex-encoded SHA-256
