"""pipx / python -m entry — thin dispatch only."""

from keen_platypus.dispatch import main_kp


def main() -> None:
    main_kp()


if __name__ == "__main__":
    main()
