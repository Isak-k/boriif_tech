package com.example.app_discovery

import android.content.Context
import android.view.LayoutInflater
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.RatingBar
import android.widget.TextView
import com.google.android.gms.ads.nativead.MediaView
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdView
import io.flutter.plugins.googlemobileads.NativeAdFactory

/**
 * Renders a Google Mobile Ads [NativeAd] into the Boriif Tech dark styled
 * [R.layout.native_ad_layout] card.
 *
 * Registered as "boriifNativeAd" from [MainActivity] and referenced by
 * `AdConfig.nativeAdFactoryId` in Dart.
 */
class BoriifNativeAdFactory(private val context: Context) : NativeAdFactory {

    override fun createNativeAd(
        nativeAd: NativeAd,
        customOptions: MutableMap<String, Any>?
    ): NativeAdView {
        val adView = LayoutInflater.from(context)
            .inflate(R.layout.native_ad_layout, null) as NativeAdView

        // Bind every supported asset view to the ad view so the SDK can
        // register impressions and clicks on our custom layout.
        adView.setMediaView(adView.findViewById<MediaView>(R.id.ad_media))
        adView.setHeadlineView(adView.findViewById(R.id.ad_headline))
        adView.setBodyView(adView.findViewById(R.id.ad_body))
        adView.setCallToActionView(adView.findViewById(R.id.ad_call_to_action))
        adView.setIconView(adView.findViewById(R.id.ad_app_icon))
        adView.setPriceView(adView.findViewById(R.id.ad_price))
        adView.setStarRatingView(adView.findViewById(R.id.ad_stars))
        adView.setStoreView(adView.findViewById(R.id.ad_store))
        adView.setAdvertiserView(adView.findViewById(R.id.ad_advertiser))

        // The headline is guaranteed to be present on every native ad.
        (adView.headlineView as TextView).text = nativeAd.headline

        // Media content is not guaranteed; hide the media view when absent so
        // the layout does not render an empty placeholder.
        val mediaContent = nativeAd.mediaContent
        if (mediaContent == null) {
            adView.mediaView?.visibility = View.GONE
        } else {
            adView.mediaView?.visibility = View.VISIBLE
            adView.mediaView?.setMediaContent(mediaContent)
        }

        if (nativeAd.body.isNullOrEmpty()) {
            adView.bodyView?.visibility = View.GONE
        } else {
            adView.bodyView?.visibility = View.VISIBLE
            (adView.bodyView as? TextView)?.text = nativeAd.body
        }

        if (nativeAd.callToAction.isNullOrEmpty()) {
            adView.callToActionView?.visibility = View.INVISIBLE
        } else {
            adView.callToActionView?.visibility = View.VISIBLE
            (adView.callToActionView as? Button)?.text = nativeAd.callToAction
        }

        val icon = nativeAd.icon
        if (icon == null) {
            adView.iconView?.visibility = View.GONE
        } else {
            (adView.iconView as? ImageView)?.setImageDrawable(icon.drawable)
            adView.iconView?.visibility = View.VISIBLE
        }

        if (nativeAd.price.isNullOrEmpty()) {
            adView.priceView?.visibility = View.GONE
        } else {
            adView.priceView?.visibility = View.VISIBLE
            (adView.priceView as? TextView)?.text = nativeAd.price
        }

        if (nativeAd.store.isNullOrEmpty()) {
            adView.storeView?.visibility = View.GONE
        } else {
            adView.storeView?.visibility = View.VISIBLE
            (adView.storeView as? TextView)?.text = nativeAd.store
        }

        if (nativeAd.starRating == null) {
            adView.starRatingView?.visibility = View.GONE
        } else {
            (adView.starRatingView as? RatingBar)?.rating = nativeAd.starRating!!.toFloat()
            adView.starRatingView?.visibility = View.VISIBLE
        }

        if (nativeAd.advertiser.isNullOrEmpty()) {
            adView.advertiserView?.visibility = View.GONE
        } else {
            adView.advertiserView?.visibility = View.VISIBLE
            (adView.advertiserView as? TextView)?.text = nativeAd.advertiser
        }

        // Transfer the native ad to the view and let the SDK handle clicks.
        adView.setNativeAd(nativeAd)

        return adView
    }
}
