package ir.dpb.gateway

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.*
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private sealed class Item {
    data class Card(val title: String, val body: String, val ok: Boolean? = null) : Item()
    data class Action(val label: String, val run: () -> Unit) : Item() {
        // Compare by label only, so an unchanged screen is not rebuilt every refresh.
        override fun equals(other: Any?) = other is Action && other.label == label
        override fun hashCode() = label.hashCode()
    }
}

class MainActivity : Activity() {
    private val green = Color.parseColor("#2ECC8F")
    private val surface = Color.parseColor("#16191C")
    private val muted = Color.parseColor("#9AA4AD")
    private val tabs = listOf("داشبورد", "پیامک", "تماس", "اتصال", "مجوزها", "عیب‌یابی", "تنظیمات")
    private var tab = 0
    private var shown: List<Item> = emptyList()
    private lateinit var content: LinearLayout
    private lateinit var scroll: ScrollView
    private val tabViews = ArrayList<TextView>()
    private val handler = Handler(Looper.getMainLooper())
    private val hub by lazy { Hub.get(this) }

    private val permissions = listOf(
        Triple("android.permission.RECEIVE_SMS", "دریافت پیامک", "برای ارسال پیامک‌های ورودی به آیفون"),
        Triple("android.permission.SEND_SMS", "ارسال پیامک", "برای ارسال پیامکی که روی آیفون می‌نویسید"),
        Triple("android.permission.READ_PHONE_STATE", "وضعیت تماس", "برای تشخیص زنگ خوردن و پایان تماس"),
        Triple("android.permission.READ_CALL_LOG", "شماره تماس‌گیرنده", "اندروید شماره را فقط با این مجوز می‌دهد"),
        Triple("android.permission.CALL_PHONE", "شماره‌گیری", "برای تماسی که از آیفون درخواست می‌کنید"),
        Triple("android.permission.READ_CONTACTS", "مخاطبین", "برای نمایش نام مخاطبین روی آیفون"),
        Triple("android.permission.ANSWER_PHONE_CALLS", "پاسخ و قطع تماس", "برای دکمه‌های پاسخ و قطع روی آیفون"),
        Triple("android.permission.BLUETOOTH_ADVERTISE", "بلوتوث (دستگاه‌های نزدیک)", "برای هشدار وقتی برنامه آیفون در پس‌زمینه است"),
        Triple("android.permission.BLUETOOTH_CONNECT", "اتصال بلوتوث", "همراه مجوز بالا"),
        Triple("android.permission.POST_NOTIFICATIONS", "اعلان", "برای نمایش روشن بودن سرویس"),
    )

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
    private fun rounded(color: Int) = GradientDrawable().apply { setColor(color); setCornerRadius(dp(14).toFloat()) }

    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        tab = saved?.getInt("tab") ?: 0
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.parseColor("#0B0D0F"))
            layoutDirection = View.LAYOUT_DIRECTION_RTL
        }
        root.addView(TextView(this).apply {
            text = "DualPhone Bridge Gateway"; textSize = 20f; setTextColor(Color.WHITE)
            typeface = Typeface.DEFAULT_BOLD; setPadding(dp(18), dp(18), dp(18), dp(10))
        })
        val bar = LinearLayout(this)
        tabs.forEachIndexed { i, name ->
            val view = TextView(this).apply {
                text = name; textSize = 14f; setPadding(dp(14), dp(9), dp(14), dp(9))
                setOnClickListener { tab = i; shown = emptyList(); render(); scroll.scrollTo(0, 0) }
            }
            tabViews.add(view)
            bar.addView(view, LinearLayout.LayoutParams(-2, -2).apply { marginEnd = dp(6) })
        }
        root.addView(HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false; setPadding(dp(12), 0, dp(12), dp(8)); addView(bar)
        })
        content = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(14), dp(4), dp(14), dp(24)) }
        scroll = ScrollView(this).apply { addView(content) }
        root.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
        setContentView(root)
    }

    override fun onSaveInstanceState(out: Bundle) { out.putInt("tab", tab); super.onSaveInstanceState(out) }

    private val refresh = object : Runnable {
        override fun run() { render(); handler.postDelayed(this, 2000) }
    }

    override fun onResume() {
        super.onResume()
        if (hub.prefs.getBoolean("enabled", false) && !hub.serviceRunning) GatewayService.start(this)
        handler.post(refresh)
    }

    override fun onPause() { handler.removeCallbacks(refresh); super.onPause() }

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, results: IntArray) = render()

    private fun render() {
        tabViews.forEachIndexed { i, v ->
            v.background = rounded(if (i == tab) green else surface)
            v.setTextColor(if (i == tab) Color.BLACK else muted)
        }
        val items = page()
        if (items == shown) return
        shown = items
        content.removeAllViews()
        items.forEach { item ->
            val view: View = when (item) {
                is Item.Card -> LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL; background = rounded(surface)
                    setPadding(dp(16), dp(13), dp(16), dp(13))
                    addView(TextView(context).apply {
                        text = item.title; textSize = 13f
                        setTextColor(when (item.ok) { true -> green; false -> Color.parseColor("#FF8A65"); null -> muted })
                    })
                    addView(TextView(context).apply {
                        text = item.body; textSize = 16f; setTextColor(Color.WHITE); setPadding(0, dp(4), 0, 0)
                        setTextIsSelectable(true); textDirection = View.TEXT_DIRECTION_FIRST_STRONG
                    })
                }
                is Item.Action -> TextView(this).apply {
                    text = item.label; textSize = 15f; gravity = Gravity.CENTER; setTextColor(green)
                    background = rounded(Color.parseColor("#14261F")); setPadding(dp(12), dp(13), dp(12), dp(13))
                    setOnClickListener { item.run(); shown = emptyList(); render() }
                }
            }
            content.addView(view, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, -2).apply { bottomMargin = dp(10) })
        }
    }

    private fun has(p: String) = Compat.granted(this, p) ||
        // Older Android versions do not define these as runtime permissions.
        (android.os.Build.VERSION.SDK_INT < 31 && p.contains("BLUETOOTH_")) ||
        (android.os.Build.VERSION.SDK_INT < 33 && p.endsWith("POST_NOTIFICATIONS"))

    private fun open(intent: Intent) {
        try { startActivity(intent) } catch (e: Exception) { Toast.makeText(this, "این صفحه در گوشی شما باز نشد", Toast.LENGTH_LONG).show() }
    }

    private fun confirm(question: String, yes: () -> Unit) {
        AlertDialog.Builder(this).setMessage(question)
            .setPositiveButton("بله") { _, _ -> yes(); shown = emptyList(); render() }
            .setNegativeButton("خیر", null).show()
    }

    private fun time(ms: Long) = SimpleDateFormat("MM/dd HH:mm", Locale.US).format(Date(ms))

    private fun page(): List<Item> {
        val s = hub.status()
        val running = hub.serviceRunning
        val optimized = !(getSystemService(Context.POWER_SERVICE) as PowerManager).isIgnoringBatteryOptimizations(packageName)
        fun yes(key: String) = if (s.optBoolean(key)) "فعال" else "مجوز داده نشده"
        val ips = hub.addresses().joinToString("\n").ifEmpty { "شبکه محلی پیدا نشد. هات‌اسپات را روشن کنید." }
        return when (tab) {
            0 -> listOf(
                Item.Card("سرویس درگاه", if (running) "روشن، پورت ${hub.server.port}" else "خاموش", running),
                Item.Action(if (running) "خاموش کردن درگاه" else "روشن کردن درگاه") {
                    hub.prefs.edit().putBoolean("enabled", !running).commit()
                    if (running) GatewayService.stop(this) else GatewayService.start(this)
                },
                Item.Card("آیفون متصل (Wi-Fi)", if (hub.server.clientCount > 0) "متصل" else "متصل نیست", hub.server.clientCount > 0),
                Item.Card("سیم‌کارت", if (s.optBoolean("simReady")) s.optString("carrier").ifEmpty { "آماده" } else "آماده نیست", s.optBoolean("simReady")),
                Item.Card("مخاطبین", yes("canReadContacts"), s.optBoolean("canReadContacts")),
                Item.Card("اینترنت گوشی", s.optString("internet").ifEmpty { "قطع" }),
                Item.Card("باتری", "${s.optInt("battery")}٪" + if (s.optBoolean("charging")) " (در حال شارژ)" else ""),
                Item.Card("بهینه‌سازی باتری", if (optimized) "فعال است و ممکن است سرویس را متوقف کند" else "برای این برنامه غیرفعال است", !optimized),
            )
            1 -> listOf(
                Item.Card("دریافت پیامک", yes("canReceiveSms"), s.optBoolean("canReceiveSms")),
                Item.Card("ارسال پیامک", yes("canSendSms"), s.optBoolean("canSendSms")),
            ) + hub.store.latest("sms", 20).map {
                val d = it.data
                Item.Card((if (d.optString("dir") == "in") "دریافتی از " else "ارسالی به ") + d.optString("peer") + "  " + time(d.optLong("time")), d.optString("body"))
            }.ifEmpty { listOf(Item.Card("تاریخچه", "هنوز پیامکی ثبت نشده")) }
            2 -> listOf(
                Item.Card("تشخیص تماس", yes("canSeeCalls"), s.optBoolean("canSeeCalls")),
                Item.Card("نمایش شماره", yes("canSeeNumbers"), s.optBoolean("canSeeNumbers")),
                Item.Card("وضعیت فعلی خط", mapOf("IDLE" to "آزاد", "RINGING" to "در حال زنگ خوردن", "OFFHOOK" to "تماس برقرار یا در حال شماره‌گیری")[s.optString("callState")] ?: ""),
                Item.Card("صدای تماس", "صدای مکالمه به آیفون منتقل نمی‌شود. برای صحبت از خود گوشی سامسونگ یا هدست بلوتوث متصل به آن استفاده کنید."),
            ) + hub.store.latest("call", 15).map {
                val d = it.data
                Item.Card(time(d.optLong("time")) + "  " + d.optString("state"), d.optString("number").ifEmpty { "شماره نامشخص" })
            }
            3 -> listOf(
                Item.Card("کد جفت‌سازی (در آیفون وارد کنید)", hub.pairingCode.chunked(5).joinToString("-"), true),
                Item.Card("نشانی این گوشی", ips),
                Item.Card("پورت", ir.dpb.core.DpbServer.PORT.toString()),
                Item.Card("بلوتوث کم‌مصرف", hub.ble.state + "، مشترک: ${hub.ble.subscriberCount}", hub.ble.subscriberCount > 0),
                Item.Action("باز کردن تنظیمات هات‌اسپات") {
                    open(Intent().setClassName("com.android.settings", "com.android.settings.TetherSettings"))
                },
                Item.Action("ساخت کد جدید (قطع آیفون فعلی)") { confirm("کد فعلی باطل شود؟") { hub.resetPairingCode() } },
            )
            4 -> permissions.flatMap { (name, title, why) ->
                val ok = has(name)
                listOfNotNull(
                    Item.Card(title, why + if (ok) "\nداده شده" else "\nداده نشده", ok),
                    if (ok) null else Item.Action("اجازه دادن: $title") { requestPermissions(arrayOf(name), 1) },
                )
            } + listOf(
                Item.Card("اگر پنجره مجوز باز نشد", "در صفحه اطلاعات برنامه، منوی سه‌نقطه بالا و سپس «Allow restricted settings» را بزنید و دوباره امتحان کنید."),
                Item.Action("صفحه اطلاعات برنامه") {
                    open(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                },
                Item.Action("تنظیمات بهینه‌سازی باتری") { open(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) },
            )
            5 -> listOf(
                Item.Card("دستگاه", "${Compat.device()}، اندروید ${android.os.Build.VERSION.RELEASE}"),
                Item.Card("آخرین شماره رویداد", hub.store.lastSeq().toString()),
                Item.Card("گزارش (بدون متن پیامک و شماره)", hub.logText().ifEmpty { "خالی" }),
            )
            else -> {
                fun toggle(key: String, title: String): List<Item> {
                    val on = hub.prefs.getBoolean(key, true)
                    return listOf(Item.Card(title, if (on) "روشن" else "خاموش", on),
                        Item.Action((if (on) "خاموش کردن: " else "روشن کردن: ") + title) { hub.prefs.edit().putBoolean(key, !on).commit() })
                }
                toggle("autostart", "اجرا پس از روشن شدن گوشی") + toggle("ble", "هشدار بلوتوث") +
                    Item.Action("پاک کردن تاریخچه درگاه") { confirm("تاریخچه پیامک و تماس در این برنامه پاک شود؟") { hub.store.clearHistory() } }
            }
        }
    }
}
