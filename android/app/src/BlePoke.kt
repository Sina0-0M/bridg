package ir.dpb.gateway

import android.bluetooth.*
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.Context
import android.os.ParcelUuid
import java.util.UUID

/** BLE peripheral that sends short encrypted alerts, so a suspended iPhone app can be woken. */
class BlePoke(private val context: Context, private val log: (String) -> Unit) {
    companion object {
        val SERVICE: UUID = UUID.fromString("7a1d0001-5b1e-4c8a-9d5f-2f6b1c9e4a10")
        val ALERT: UUID = UUID.fromString("7a1d0002-5b1e-4c8a-9d5f-2f6b1c9e4a10")
        private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }

    private var gatt: BluetoothGattServer? = null
    private var characteristic: BluetoothGattCharacteristic? = null
    private val subscribers = HashSet<BluetoothDevice>()
    @Volatile var state = "خاموش"; private set
    val subscriberCount: Int get() = synchronized(subscribers) { subscribers.size }

    private val advertising = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings) { state = "در حال اعلان حضور"; log("ble advertising") }
        override fun onStartFailure(errorCode: Int) { state = "خطای اعلان $errorCode"; log("ble advertise failed $errorCode") }
    }

    private val callback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_DISCONNECTED) synchronized(subscribers) { subscribers.remove(device) }
        }

        override fun onDescriptorWriteRequest(device: BluetoothDevice, requestId: Int, descriptor: BluetoothGattDescriptor,
                                              preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray) {
            if (descriptor.uuid == CCCD) synchronized(subscribers) {
                if (value.isNotEmpty() && value[0].toInt() == 1) subscribers.add(device) else subscribers.remove(device)
            }
            if (responseNeeded) gatt?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, null)
        }
    }

    @Synchronized fun start() {
        if (gatt != null) return
        try {
            val manager = context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
            val adapter = manager.adapter
            if (adapter == null || !adapter.isEnabled) { state = "بلوتوث خاموش است"; return }
            val advertiser = adapter.bluetoothLeAdvertiser ?: run { state = "پشتیبانی نمی‌شود"; return }
            val server = manager.openGattServer(context, callback) ?: return
            val alert = BluetoothGattCharacteristic(ALERT, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0)
            alert.addDescriptor(BluetoothGattDescriptor(CCCD,
                BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
            val service = BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            service.addCharacteristic(alert)
            server.addService(service)
            try { advertiser.startAdvertising(
                AdvertiseSettings.Builder().setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
                    .setConnectable(true).setTimeout(0).build(),
                AdvertiseData.Builder().addServiceUuid(ParcelUuid(SERVICE)).build(), advertising) }
            catch (e: SecurityException) { server.close(); throw e }
            gatt = server
            characteristic = alert
        } catch (e: SecurityException) { state = "مجوز بلوتوث داده نشده" }
    }

    @Synchronized fun stop() {
        try {
            val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            adapter?.bluetoothLeAdvertiser?.stopAdvertising(advertising)
            gatt?.close()
        } catch (_: Exception) {}
        gatt = null
        synchronized(subscribers) { subscribers.clear() }
        state = "خاموش"
    }

    /** Restarts after Bluetooth was switched off and on again. */
    fun ensure() {
        val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
        if (adapter?.isEnabled != true) { if (gatt != null) stop(); state = "بلوتوث خاموش است" } else start()
    }

    @Synchronized fun poke(packet: ByteArray) {
        val alert = characteristic ?: return
        try {
            alert.value = packet
            synchronized(subscribers) { subscribers.toList() }.forEach { gatt?.notifyCharacteristicChanged(it, alert, false) }
        } catch (e: SecurityException) { log("ble notify not permitted") }
    }
}
