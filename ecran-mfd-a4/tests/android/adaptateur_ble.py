"""Faux adaptateur OBD Bluetooth LE (« OBD BLE ») pour l'émulateur Android, avec Bumble.

    pip install bumble grpcio protobuf
    python3 adaptateur_ble.py [liaison=android-netsim] [port du simulateur=35000] [nom=OBD BLE] [adresse=F0:0B:DB:1E:35:27]

Il se comporte comme un vrai : service FFF0, réponses sur FFF1 par paquets de 20 octets, commandes sur FFF2. Les octets
vont au simulateur ELM327 lancé par essai.js. Ordres lus au clavier : « off » (adaptateur éteint), « on » (rallumé).
L'adresse est de type « aléatoire fixe », celle qu'Android oublie à chaque redémarrage.
"""
import asyncio
import sys

from bumble.core import UUID, AdvertisingData
from bumble.device import Device
from bumble.gatt import Characteristic, CharacteristicValue, Service
from bumble.hci import Address
from bumble.transport import open_transport

DEFAULTS = ['android-netsim', '35000', 'OBD BLE', 'F0:0B:DB:1E:35:27']
P = Characteristic.Properties


def say(text):
    print(text, flush=True)


class Adapter:
    def __init__(self, device, port, name):
        self.device, self.port, self.on = device, port, False
        self.connection = self.writer = None
        self.tx = Characteristic(UUID('FFF1'), P.READ | P.NOTIFY, Characteristic.READABLE, b'')
        self.rx = Characteristic(UUID('FFF2'), P.WRITE | P.WRITE_WITHOUT_RESPONSE, Characteristic.WRITEABLE,
                                 CharacteristicValue(write=self.received))
        device.add_service(Service(UUID('FFF0'), [self.tx, self.rx]))
        device.advertising_data = bytes(AdvertisingData([
            (AdvertisingData.FLAGS, bytes([6])), (AdvertisingData.COMPLETE_LOCAL_NAME, name.encode())]))
        device.on('connection', self.connected)

    async def power(self, on):
        self.on = on
        if on:
            await self.device.start_advertising(auto_restart=False)
        else:
            await self.device.stop_advertising()
            if self.connection:
                await self.connection.disconnect()
        say('allumé' if on else 'éteint')

    def connected(self, connection):
        say(f'connecté : {connection.peer_address}')
        self.connection = connection
        connection.on('disconnection', self.disconnected)
        asyncio.get_running_loop().create_task(self.bridge(connection))

    def disconnected(self, reason):
        say(f'déconnecté ({reason})')
        self.connection = None
        if self.writer:
            self.writer.close()
            self.writer = None
        if self.on:      # un adaptateur allumé redevient visible dès qu'il est libre
            asyncio.get_running_loop().create_task(self.device.start_advertising(auto_restart=False))

    async def bridge(self, connection):
        reader, self.writer = await asyncio.open_connection('127.0.0.1', self.port)
        while data := await reader.read(1024):
            for i in range(0, len(data), 20):
                if self.connection is not connection:
                    return
                await self.device.notify_subscriber(connection, self.tx, data[i:i + 20])

    def received(self, _connection, value):
        if self.writer:
            self.writer.write(value)


async def main():
    link, port, name, address = sys.argv[1:] + DEFAULTS[len(sys.argv) - 1:]
    async with await open_transport(link) as hci:
        device = Device.with_hci(name, Address(address), hci.source, hci.sink)
        adapter = Adapter(device, int(port), name)
        await device.power_on()
        await adapter.power(True)
        loop = asyncio.get_running_loop()
        while line := await loop.run_in_executor(None, sys.stdin.readline):
            await adapter.power(line.strip() != 'off')


if __name__ == '__main__':
    asyncio.run(main())
