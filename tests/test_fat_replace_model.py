"""Modelo del protocolo de reemplazo de archivos FAT16 (ADR 0032, propuesto).

No prueba código del kernel. Genera cada corte posible: lo durable hasta el último
FLUSH más cualquier subconjunto de los sectores escritos después. En todos, el
volumen debe montarse y contener justo el resultado de una operación completa.
Supone que un sector de 512 B se escribe entero o no se escribe.
"""
import struct
import unittest

SECTOR, CLUSTERS, END = 512, 40, 0xFFFF
FATS, ROOTS, DATA = (1, 2), (3, 4), 5
NOTE, OTHER = b"NOTE    TXT", b"OTHER   TXT"


def le16(sector, offset):
    return struct.unpack_from("<H", sector, offset)[0]


class Disk:
    def __init__(self, sectors):
        self.sectors, self.log = sectors, []  # None en el registro es un FLUSH

    def write(self, lba, data):
        assert len(data) == SECTOR
        self.log.append((lba, bytes(data)))

    def flush(self):
        self.log.append(None)

    def flushes(self):
        return self.log.count(None)

    def current(self):
        result = list(self.sectors)
        for item in self.log:
            if item:
                result[item[0]] = item[1]
        return result


def cuts(disk):
    """Pares (contenido tras el corte, FLUSH completados)."""
    durable, pending, flushes = list(disk.sectors), [], 0
    for item in [*disk.log, None]:
        for mask in range(1 << len(pending)):
            image = list(durable)
            for i, (lba, data) in enumerate(pending):
                if mask >> i & 1:
                    image[lba] = data
            yield image, flushes
        if item:
            pending.append(item)
        else:
            for lba, data in pending:
                durable[lba] = data
            pending, flushes = [], flushes + 1
    yield durable, flushes


def mount(image):
    """Reglas de montaje de NanoOS: {nombre: (datos, clústeres, (sector, entrada))}."""
    files, owned = {}, set()
    for root in ROOTS:
        for slot in range(16):
            entry = image[root][32 * slot:32 * slot + 32]
            if entry[0] == 0:
                return files
            if entry[0] == 0xE5:
                continue
            cluster, size = struct.unpack_from("<HI", entry, 26)
            count, chain, data = (size + 511) // 512, [], b""
            assert entry[:11] not in files, "nombre duplicado"
            assert count or cluster == 0, "archivo vacío con clúster"
            for i in range(count):
                assert 2 <= cluster < CLUSTERS + 2 and cluster not in owned, "cadena inválida"
                owned.add(cluster)
                chain.append(cluster)
                data += image[DATA + cluster - 2]
                following = le16(image[FATS[0]], 2 * cluster)
                assert following == le16(image[FATS[1]], 2 * cluster), "espejos distintos"
                assert (following == END) == (i == count - 1), "longitud de cadena"
                cluster = following
            files[entry[:11]] = (data[:size], chain, (root, slot))
    return files


def replace(disk, name, data, order="correct"):
    image = disk.current()
    files = mount(image)
    old = files.get(name)
    used = {c for _, chain, _ in files.values() for c in chain}
    count = (len(data) + 511) // 512
    new = [c for c in range(2, CLUSTERS + 2) if c not in used][:count]
    assert len(new) == count

    def fat(values):
        sector = bytearray(disk.current()[FATS[0]])
        for cluster, value in values:
            struct.pack_into("<H", sector, 2 * cluster, value)
        for lba in FATS:
            disk.write(lba, sector)

    def release():
        if old and old[1]:
            fat([(c, 0) for c in old[1]])

    def publish():
        root, slot = old[2] if old else next((r, s) for r in ROOTS for s in range(16) if image[r][32 * s] in (0, 0xE5))
        sector = bytearray(image[root])
        if not old and sector[32 * slot] == 0:  # consume el fin de directorio: el siguiente debe serlo ya
            if slot < 15:
                sector[32 * (slot + 1)] = 0
            elif root != ROOTS[-1] and image[root + 1][0] != 0:
                following = bytearray(image[root + 1])
                following[0] = 0
                disk.write(root + 1, following)
                disk.flush()
        entry = bytearray(32)
        entry[:12] = name + b"\x20"
        struct.pack_into("<HI", entry, 26, new[0] if new else 0, len(data))
        sector[32 * slot:32 * slot + 32] = entry
        disk.write(root, sector)

    for i, cluster in enumerate(new):
        disk.write(DATA + cluster - 2, data[512 * i:512 * i + 512].ljust(512, b"\0"))
    if new:
        fat(list(zip(new, [*new[1:], END])))
    if order != "publish before data":
        disk.flush()
    if order == "release before publish":
        release()
    publish()
    if order != "release before flush":
        disk.flush()
    if order != "release before publish":
        release()


def volume(entries=1, garbage=False):
    sectors = [bytearray(SECTOR) for _ in range(DATA + CLUSTERS)]
    for lba in FATS:
        struct.pack_into("<HH", sectors[lba], 0, 0xFFF8, END)
    for i in range(32):
        entry = bytearray(32)
        if i < entries:
            entry[:12] = b"F%-10d\x20" % i
        elif garbage and i > entries:  # tras el fin de directorio puede haber cualquier cosa
            entry[:12] = b"GARBAGE TXT\x20"
            struct.pack_into("<HI", entry, 26, 5, 16)
        sectors[ROOTS[i // 16]][32 * (i % 16):32 * (i % 16) + 32] = entry
    return Disk([bytes(s) for s in sectors])


OPERATIONS = [(NOTE, b"A" * 1300), (NOTE, b"B" * 700), (OTHER, b"C" * 1500), (NOTE, b"D" * 2000),
              (OTHER, b""), (NOTE, b"E" * 512), (OTHER, b"F" * 600)]


def contents(image):
    return {name: data for name, (data, _, _) in mount(image).items()}


def check(disk, order="correct"):
    states, confirmed = [contents(disk.sectors)], []
    for name, data in OPERATIONS:
        replace(disk, name, data, order)
        states.append({**states[-1], name: data})
        confirmed.append(disk.flushes())
    assert contents(disk.current()) == states[-1]
    count = 0
    for image, flushes in cuts(disk):
        done = sum(limit <= flushes for limit in confirmed)
        # Lo confirmado no se pierde; lo pendiente está entero o no está.
        assert contents(image) in states[done:done + 2], "mezcla o pérdida"
        count += 1
    return count


class FatReplaceModelTest(unittest.TestCase):
    def test_every_cut(self):
        for entries, garbage in ((1, False), (3, True), (15, False), (15, True)):
            with self.subTest(entries=entries, garbage=garbage):
                self.assertGreater(check(volume(entries, garbage)), 600)

    def test_wrong_orders_are_detected(self):
        for order in ("publish before data", "release before flush", "release before publish"):
            with self.subTest(order=order), self.assertRaises(AssertionError):
                check(volume(), order)


if __name__ == "__main__":
    unittest.main()
