package ir.dpb.gateway;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.telephony.TelephonyManager;

/** Android 8+ USSD request. Written in Java because the callback is an abstract class. */
public final class UssdBridge extends android.telephony.TelephonyManager$UssdResponseCallback {
    public interface Sink { void done(boolean ok, String text); }

    private final Sink sink;
    private UssdBridge(Sink sink) { this.sink = sink; }

    @Override public void onReceiveUssdResponse(TelephonyManager tm, String request, CharSequence response) {
        sink.done(true, String.valueOf(response));
    }

    @Override public void onReceiveUssdResponseFailed(TelephonyManager tm, String request, int code) {
        sink.done(false, "failed " + code);
    }

    public static void send(Context context, String code, Sink sink) throws Exception {
        TelephonyManager tm = (TelephonyManager) context.getSystemService(Context.TELEPHONY_SERVICE);
        Class<?> callback = Class.forName("android.telephony.TelephonyManager$UssdResponseCallback");
        TelephonyManager.class.getMethod("sendUssdRequest", String.class, callback, Handler.class)
            .invoke(tm, code, new UssdBridge(sink), new Handler(Looper.getMainLooper()));
    }
}
