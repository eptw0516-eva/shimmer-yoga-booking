<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { ArrowUpRight, CalendarDays, ChevronRight, Clock3, Ticket, WalletCards, Users, X } from 'lucide-vue-next'
import { useBookingStore } from '../stores/bookingStore'
import { formatTaiwanDateTime } from '../utils/date'
const store = useBookingStore()
onMounted(() => void store.loadUserData())
const upcoming = computed(() => store.activeBookings.filter((booking) => booking.class))
const sharingPackage = ref<import('../types/database').UserPackage | null>(null)
const friendPhone = ref('')
const transferPackage = ref<import('../types/database').UserPackage | null>(null)
const recipientPhone = ref('')
const transferCredits = ref(1)
const transferring = ref(false)
async function transfer() {
  if (transferring.value) return
  if (!recipientPhone.value.trim()) { store.notify('請輸入受讓人的手機號碼。', 'error'); return }
  if (!transferPackage.value) { store.notify('請先選擇要轉移的票券。', 'error'); return }
  if (!Number.isInteger(transferCredits.value) || transferCredits.value < 1) { store.notify('請輸入有效的轉移堂數。', 'error'); return }
  if (transferCredits.value > transferPackage.value.remaining_credits) { store.notify('轉移堂數不可超過來源票券剩餘堂數。', 'error'); return }
  transferring.value = true
  if (transferPackage.value && await store.transferCredits(transferPackage.value.id, recipientPhone.value, transferCredits.value)) {
    recipientPhone.value = ''
    transferCredits.value = 1
    transferPackage.value = null
  }
  transferring.value = false
}
async function addFriend() {
  if (sharingPackage.value && await store.sharePackage(sharingPackage.value.id, friendPhone.value)) {
    friendPhone.value = ''
    sharingPackage.value = null
  }
}
function packageDisplayName(item: import('../types/database').UserPackage) {
  return item.source_package_name
    || (item.package_name && item.package_name !== '未命名方案' ? item.package_name : null)
    || item.plan_name
    || '瑜珈堂數票券'
}
async function cancel(booking: Parameters<typeof store.cancelBooking>[0]) { if (window.confirm('確定要取消這堂課嗎？堂數會退回。')) await store.cancelBooking(booking) }
</script>

<template>
  <div class="animate-rise space-y-5">
    <section class="relative overflow-hidden rounded-[28px] bg-[#d9c8a9] p-5 text-ink"><WalletCards class="absolute -right-2 -top-2 h-28 w-28 rotate-12 text-white/25" /><p class="relative mb-1 text-xs tracking-[.16em] text-ink/60">ACTIVE PACKAGES</p><p class="relative font-display text-xl">我的練習方案</p><div class="relative mt-5 flex items-end justify-between"><div><strong class="font-display text-5xl">{{ store.availableCredits }}</strong><span class="ml-2 text-sm">堂可用</span></div><span class="rounded-full bg-white/50 px-3 py-1 text-[11px]">共 {{ store.packages.length }} 份票券</span></div></section>
    <section><div class="mb-3 flex items-center justify-between"><h2 class="font-display text-xl">即將到來</h2><span class="rounded-full bg-[#eef3ee] px-2.5 py-1 text-[11px] text-sage">{{ upcoming.length }} 堂</span></div>
      <div v-if="upcoming.length" class="space-y-3"><article v-for="booking in upcoming" :key="booking.id" class="rounded-3xl border border-sand bg-white p-4"><div class="flex items-start justify-between"><div><p class="mb-1 text-[11px] text-clay">{{ formatTaiwanDateTime(booking.class!.start_time) }}</p><h3 class="font-semibold">{{ booking.class!.title }}</h3></div><CalendarDays :size="19" class="text-sage" /></div><div class="mt-3 flex items-center gap-3 text-[11px] text-stone-500"><span class="flex items-center gap-1"><Clock3 :size="13" />{{ formatTaiwanDateTime(booking.class!.end_time) }} 結束</span><span>{{ booking.class!.instructor_name }} · {{ booking.class!.room }}</span></div><button class="mt-4 flex w-full items-center justify-center gap-1 border-t border-sand pt-3 text-xs text-stone-400" @click="cancel(booking)">取消預約 <ChevronRight :size="13" /></button></article></div>
      <div v-else class="rounded-3xl bg-white py-8 text-center text-sm text-stone-400">目前沒有即將到來的課程。</div>
    </section>
    <section><div class="mb-3 flex items-center justify-between"><h2 class="font-display text-xl">我的票券</h2><span class="text-xs text-sage">共 {{ store.packages.length }} 份</span></div><div v-if="!store.packages.length" class="rounded-3xl bg-white p-6 text-center text-sm text-stone-500">目前還沒有已核款票券。完成購課並由管理員確認入帳後，票券會顯示在這裡。</div><div v-else class="space-y-3"><article v-for="item in store.packages" :key="item.id" class="rounded-3xl border border-sand bg-white p-4"><div class="flex items-center gap-3"><span class="grid h-10 w-10 place-items-center rounded-2xl bg-[#f4ede7] text-clay"><Ticket :size="19" /></span><div class="flex-1"><p class="text-sm font-semibold">{{ item.package_name ?? item.plan_name ?? '瑜珈堂數方案' }}</p><p class="mt-1 text-[11px] leading-relaxed text-stone-500">{{ item.plan_description || '微光空中瑜珈練習方案' }}</p><p class="mt-1 text-[11px] text-stone-400">有效至 {{ formatTaiwanDateTime(item.valid_until) }} · {{ item.shareable ? '可共享給親友' : '限本人使用' }}</p></div><span class="text-xs font-medium text-sage">{{ item.status === 'active' ? '使用中' : item.status }}</span></div><div class="mt-4 grid grid-cols-2 gap-2 rounded-2xl bg-[#faf8f5] p-3 text-xs text-stone-500"><span>剩餘 <strong class="text-lg text-sage">{{ item.remaining_credits }}</strong> 堂</span><span>購買 <strong class="text-lg text-sage">{{ item.initial_credits ?? item.total_credits }}</strong> 堂</span><span>購買金額 <strong class="text-sage">NT$ {{ item.purchase_amount ?? '—' }}</strong></span><span>單堂金額 <strong class="text-sage">NT$ {{ item.unit_price ?? '—' }}</strong></span></div><div class="mt-3 rounded-xl border border-sand bg-white px-3 py-2 text-[11px] leading-relaxed text-stone-500"><strong class="text-sage">共享課程在哪裡：</strong>本票券卡片中的「共享設定」可綁定親友手機；「轉移堂數」可將堂數永久轉給已註冊會員。</div><div class="mt-3 flex flex-wrap justify-end gap-2"><button v-if="item.shareable || item.shared_with_phones?.length" class="flex items-center gap-1 rounded-xl bg-[#efeff7] px-3 py-2 text-xs font-semibold text-sage" @click="sharingPackage = item"><Users :size="14" />共享設定</button><button v-if="item.remaining_credits > 0" class="rounded-xl border border-clay px-3 py-2 text-xs font-semibold text-clay" @click="transferPackage = item; transferCredits = 1; recipientPhone = ''">轉移堂數</button></div><div v-if="item.transferred_from_name || item.source_package_name || item.note?.includes('轉移')" class="mt-3 rounded-xl bg-[#fff7ed] px-3 py-2 text-[11px] text-clay"><p>原始課程方案：{{ packageDisplayName(item) }}</p><p v-if="item.transferred_from_name">由 {{ item.transferred_from_name }}{{ item.transferred_from_email ? `（${item.transferred_from_email}）` : '' }} 轉移過來</p></div><div v-if="item.shared_with_phones?.length" class="mt-3 border-t border-sand pt-3 text-[11px] text-stone-400">共享親友：{{ item.shared_with_phones.join('、') }}</div></article></div></section>
    <div v-if="transferPackage" class="fixed inset-0 z-30 flex items-end justify-center bg-ink/30 p-4 sm:items-center"><section class="w-full max-w-[398px] rounded-[28px] bg-cream p-5 shadow-xl"><div class="mb-4 flex items-center justify-between"><div><p class="text-xs text-clay">TRANSFER CREDITS</p><h2 class="font-display text-xl">轉移堂數給另一位會員</h2></div><button class="text-stone-400" @click="transferPackage = null"><X :size="19" /></button></div><p class="mb-4 text-xs leading-relaxed text-stone-500">目前票券剩餘 {{ transferPackage.remaining_credits }} 堂；輸入對方已註冊的手機號碼與轉移堂數。</p><input v-model="recipientPhone" inputmode="tel" maxlength="10" placeholder="對方手機號碼，例如 0912345678" class="mb-3 w-full rounded-xl border border-sand bg-white px-3 py-3 text-sm" /><label class="mb-4 block text-xs text-stone-500">轉移堂數<input v-model.number="transferCredits" type="number" min="1" :max="transferPackage.remaining_credits" class="mt-1 w-full rounded-xl border border-sand bg-white px-3 py-3 text-sm" /></label><button class="w-full rounded-2xl bg-clay py-3 text-sm font-semibold text-white disabled:opacity-50" :disabled="transferring" @click="transfer">{{ transferring ? '轉移中…' : '確認轉移' }}</button></section></div>
    <div v-if="sharingPackage" class="fixed inset-0 z-30 flex items-end justify-center bg-ink/30 p-4 sm:items-center"><section class="w-full max-w-[398px] rounded-[28px] bg-cream p-5 shadow-xl"><div class="mb-4 flex items-center justify-between"><div><p class="text-xs text-clay">SHARED PACKAGE</p><h2 class="font-display text-xl">共享給親友</h2></div><button class="text-stone-400" @click="sharingPackage = null"><X :size="19" /></button></div><p class="mb-4 text-xs leading-relaxed text-stone-500">輸入親友手機號碼，對方登入後即可共用此堂數包預約課程。</p><input v-model="friendPhone" inputmode="tel" placeholder="例如 0912345678" class="mb-4 w-full rounded-xl border border-sand bg-white px-3 py-3 text-sm outline-none focus:border-sage" /><button class="w-full rounded-2xl bg-sage py-3 text-sm font-semibold text-white" @click="addFriend">綁定親友</button></section></div>
    <div v-if="store.toast" class="fixed left-1/2 top-5 z-40 w-[calc(100%-2rem)] max-w-[398px] -translate-x-1/2 rounded-2xl bg-ink px-4 py-3 text-sm text-white shadow-lg">{{ store.toast.message }}</div>
  </div>
</template>
