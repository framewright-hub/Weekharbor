"""Weekharbor T01–T05. Run with Python 3. No dependencies or network."""
from itertools import combinations

# Day 0 is Monday. Each day contains a single uninterrupted study window.
# An index represents 30 minutes. A and C are divisible, B is continuous.
def schedules(lengths, release):
    slots = {(d, i) for d, n in enumerate(lengths) for i in range(n)}
    for d, n in enumerate(lengths[:3]):
        if d < release:
            continue
        for start in range(n - 3):
            lab = {(d, i) for i in range(start, start + 4)}
            eligible = sorted(x for x in slots - lab if x[0] <= 1)
            for stats in combinations(eligible, 3):
                for reading in combinations(sorted(slots - lab - set(stats)), 5):
                    yield stats, sorted(lab), reading

CASES = [
    ('T01', [4, 3, 4, 3], 0, 756, 'baseline, lab open Monday'),
    ('T02', [4, 3, 2, 3], 0, 1, 'Wednesday shift'),
    ('T03', [4, 3, 2, 3], 1, 0, 'shift, lab opens Tuesday'),
    ('T04', [4, 3, 3, 3], 1, 0, 'shift, lab opens Tuesday, add 30m Wednesday'),
    ('T05', [4, 4, 2, 3], 1, 24, 'shift, lab opens Tuesday, add 30m Tuesday'),
]
if __name__ == '__main__':
    for name, windows, day, expected, description in CASES:
        count = sum(1 for _ in schedules(windows, day))
        if count != expected:
            raise AssertionError((name, count, expected))
        print(f'{name} OK   {count:3}   {description}')
