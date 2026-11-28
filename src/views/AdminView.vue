<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { CalendarPlus, ChevronRight, Minus, Plus, Search, Settings2, UserRound, ReceiptText, X } from 'lucide-vue-next'
import { useRouter } from 'vue-router'
import { supabase } from '../services/supabase'
import { useBookingStore } from '../stores/bookingStore'
import { formatTaiwanDate, formatTaiwanDateTime, formatTaiwanTime, isoToTaiwanInput, taiwanDateAndTimeToIso, taiwanInputToIso } from '../utils/date'
import type { CourseType, Profile, YogaClass } from '../types/database'

const store = useBookingStore()
const router = useRouter()
const search = ref('')
const activeTab = ref<'students' | 'classes'>('students')
const students = ref<Array<{ id: string; name: string; phone: string; credits: number }>>([])
const classParticipants = ref<Record<string, { bookings: Array<{ name: string; phone: string }>; waitlist: Array<{ name: string; phone: string; position: number }> }>>({})
const instructors = ref<Profile[]>([])
const showClassForm = ref(false)
const editingClass = ref<YogaClass | null>(null)
const editingPeriodId = ref<string | null>(null)
const popupStyle = ref<Record<string, string>>({})
function positionPopup(_event?: Event) {
  const viewportWidth = window.innerWidth
  const viewportHeight = window.innerHeight
  const shell = document.querySelector<HTMLElement>('[data-app-shell]')
  const shellRect = shell?.getBoundingClientRect()
  const shellWidth = Math.min(430, viewportWidth, shellRect?.width ?? viewportWidth)
  const shellLeft = shellRect ? shellRect.left : Math.max(0, (viewportWidth - shellWidth) / 2)
  const width = shellWidth - 24
  const maxHeight = Math.min(620, viewportHeight - 48)
  const top = Math.max(24, (viewportHeight - maxHeight) / 2)
  popupStyle.value = {
    top: `${top}px`,
    left: `${shellLeft + (shellWidth - width) / 2}px`,
    width: `${width}px`,
    maxHeight: `${maxHeight}px`,
  }
}
const classForm = ref({ title: '', instructor_id: '', course_type: '常態課' as CourseType, room: 'A 教室', start_time: '', duration_minutes: 60, capacity: 12, level: '初階' as YogaClass['level'], description: '', instructor_bio: '', weekday: 1, start_date: '', end_date: '' })
const editingDuration = ref(60)
const classCancellationReason = ref('')
const periodCancellationReason = ref('')
const selectedInstructor = computed(() => instructors.value.find((item) => item.id === classForm.value.instructor_id))
const formatClassDate = formatTaiwanDate
const formatClassTime = formatTaiwanTime
function calculatedEndTime(start: string, duration: number) {
  if (!start || duration <= 0) return ''
  const [hours, minutes] = start.split(':').map(Number)
  const totalMinutes = hours * 60 + minutes + duration
  return `${String(Math.floor(totalMinutes / 60) % 24).padStart(2, '0')}:${String(totalMinutes % 60).padStart(2, '0')}`
}
const recurringEndTime = computed(() => calculatedEndTime(classForm.value.start_time, classForm.value.duration_minutes))
const durationForClass = (item: YogaClass) => Math.round((new Date(item.end_time).getTime() - new Date(item.start_time).getTime()) / 60000)
function endIsoAfterDuration(startInput: string, duration: number) {
  return new Date(new Date(taiwanInputToIso(startInput)).getTime() + duration * 60000).toISOString()
}
async function adjust(index: number, amount: number) {
  if (!supabase) { store.notify('目前無法連線到資料庫。', 'error'); return }
  const student = students.value[index]
  const { error } = await supabase.rpc('adjust_member_credits', {
    p_user_id: student.id,
    p_delta: amount,
    p_note: amount > 0 ? '管理員贈送堂數' : '管理員扣除堂數',
  } as never)
  if (error) { store.notify(error.message.includes('INSUFFICIENT_CREDITS') ? '學員可用堂數不足，無法扣除。' : `堂數調整失敗：${error.message}`, 'error'); return }
  await loadStudents()
  store.notify(amount > 0 ? '已贈送堂數並寫入資料庫。' : '已扣除堂數並寫入資料庫。')
}
function localDateTime(date: string, time: string) { return taiwanDateAndTimeToIso(date, time) }
async function addClass() {
  const form = classForm.value
  if (!form.title || !form.instructor_id || !form.start_date || !form.end_date || !form.start_time || !Number.isInteger(form.duration_minutes) || form.duration_minutes < 1) { store.notify('請完整填寫課程、老師、日期、開始時間與課程分鐘數。', 'error'); return }
  const instructor = selectedInstructor.value
  if (!instructor) { store.notify('請選擇有效的授課老師。', 'error'); return }
  const firstStart = localDateTime(form.start_date, form.start_time)
  if (editingPeriodId.value && supabase) {
    const periodId = editingPeriodId.value
    const periodUpdate = {
      title: form.title,
      course_name: form.title,
      course_type: form.course_type,
      start_date: form.start_date,
      end_date: form.end_date,
      start_time: form.start_time,
      duration_minutes: form.duration_minutes,
      instructor_id: instructor.id,
      instructor_name: instructor.full_name,
      instructor_bio: form.instructor_bio,
      room: form.room,
      capacity: form.capacity,
      level: form.level,
      description: form.description,
      weekdays: [form.weekday],
    }
    const { error: periodError } = await supabase.from('course_periods').update(periodUpdate as never).eq('id', periodId)
    if (periodError) { store.notify(`課程期別更新失敗：${periodError.message}`, 'error'); return }
    const { error: truncateError } = await supabase.rpc('truncate_course_period', {
      p_period_id: periodId,
      p_end_date: form.end_date,
      p_reason: periodCancellationReason.value.trim() || null,
    } as never)
    if (truncateError) { store.notify(`課程期別結束日期更新失敗：${truncateError.message}`, 'error'); return }
    const periodClasses = store.classes.filter((item) => item.period_id === periodId)
    for (const item of periodClasses) {
      const existingDate = isoToTaiwanInput(item.start_time).slice(0, 10)
      const start = taiwanDateAndTimeToIso(existingDate, form.start_time)
      const end = new Date(new Date(start).getTime() + form.duration_minutes * 60000).toISOString()
      await store.updateClass(item.id, {
        title: form.title,
        instructor_id: instructor.id,
        instructor_name: instructor.full_name,
        instructor_bio: form.instructor_bio,
        course_type: form.course_type,
        room: form.room,
        level: form.level,
        description: form.description,
        capacity: form.capacity,
        start_time: start,
        end_time: end,
      })
    }
    editingPeriodId.value = null
    showClassForm.value = false
    await loadPeriods()
    await store.loadSchedule()
    store.notify('課程期別及展開課堂已更新。')
    return
  }
  const success = await store.createRecurringClasses({
    title: form.title, instructor_id: instructor.id, instructor_name: instructor.full_name,
    instructor_bio: form.instructor_bio || '', course_type: form.course_type, room: form.room,
    start_time: firstStart, end_time: endIsoAfterDuration(`${form.start_date}T${form.start_time}`, form.duration_minutes),
    capacity: form.capacity, level: form.level, description: form.description,
  }, form.weekday, form.start_date, form.end_date)
  if (success) { showClassForm.value = false; await store.loadSchedule(); form.title = ''; form.instructor_id = ''; form.start_date = ''; form.end_date = ''; form.start_time = ''; form.duration_minutes = 60; form.description = '' }
}
async function loadInstructors() {
  if (!supabase) return
  const { data, error } = await supabase.from('profiles').select('*').eq('is_instructor', true).eq('is_active', true).order('full_name')
  if (error) store.notify(`老師載入失敗：${error.message}`, 'error')
  else instructors.value = (data ?? []) as Profile[]
}
async function loadStudents() {
  if (!supabase) return
  const { data: profiles, error } = await supabase.from('profiles').select('id,full_name,phone') as unknown as { data: Array<{ id: string; full_name: string | null; phone: string | null }> | null; error: { message: string } | null }
  if (error) { store.notify(`會員載入失敗：${error.message}`, 'error'); return }
  const { data: packages, error: packageError } = await supabase.from('user_packages').select('user_id,remaining_credits') as unknown as { data: Array<{ user_id: string; remaining_credits: number }> | null; error: { message: string } | null }
  if (packageError) { store.notify(`票券載入失敗：${packageError.message}`, 'error'); return }
  const totals = (packages ?? []).reduce<Record<string, number>>((result, item) => { result[item.user_id] = (result[item.user_id] ?? 0) + item.remaining_credits; return result }, {})
  students.value = (profiles ?? []).map((profile) => ({ id: profile.id, name: profile.full_name || '未設定姓名', phone: profile.phone || '未設定電話', credits: totals[profile.id] ?? 0 }))
}
async function loadClassParticipants() {
  if (!supabase) return
  const [bookingResult, waitlistResult] = await Promise.all([
    supabase.from('bookings').select('class_id,user_id,status,profile:profiles(full_name,phone)').eq('status', 'confirmed'),
    supabase.from('class_waitlists').select('class_id,user_id,position,status,profile:profiles(full_name,phone)').eq('status', 'pending').order('position'),
  ])
  if (bookingResult.error) { store.notify(`預約名單載入失敗：${bookingResult.error.message}`, 'error'); return }
  if (waitlistResult.error) { store.notify(`候補名單載入失敗：${waitlistResult.error.message}`, 'error'); return }
  const result: Record<string, { bookings: Array<{ name: string; phone: string }>; waitlist: Array<{ name: string; phone: string; position: number }> }> = {}
  for (const item of (bookingResult.data ?? []) as Array<{ class_id: string; profile?: { full_name?: string | null; phone?: string | null } | null }>) {
    const group = result[item.class_id] ?? { bookings: [], waitlist: [] }
    group.bookings.push({ name: item.profile?.full_name || '未設定姓名', phone: item.profile?.phone || '未設定電話' })
    result[item.class_id] = group
  }
  for (const item of (waitlistResult.data ?? []) as Array<{ class_id: string; position: number; profile?: { full_name?: string | null; phone?: string | null } | null }>) {
    const group = result[item.class_id] ?? { bookings: [], waitlist: [] }
    group.waitlist.push({ name: item.profile?.full_name || '未設定姓名', phone: item.profile?.phone || '未設定電話', position: item.position })
    result[item.class_id] = group
  }
  classParticipants.value = result
}
function editClass(event: Event, item: YogaClass) { positionPopup(event); editingClass.value = { ...item, start_time: isoToTaiwanInput(item.start_time), end_time: isoToTaiwanInput(item.end_time) }; editingDuration.value = durationForClass(item) }
async function stopClass() {
  if (!editingClass.value || !supabase) return
  if (!window.confirm(`確定停課「${editingClass.value.title}」？已報名學員將取消並退回堂數。`)) return
  const { error } = await supabase.rpc('cancel_class_instance', {
    p_class_id: editingClass.value.id,
    p_reason: classCancellationReason.value.trim() || '管理員停課',
  } as never)
  if (error) { store.notify(`停課失敗：${error.message}`, 'error'); return }
  editingClass.value = null
  classCancellationReason.value = ''
  await store.loadSchedule()
  await loadClassParticipants()
  store.notify('課程已停課，已報名資料與候補已取消並退回堂數。')
}
async function saveClass() {
  if (!editingClass.value) return
  if (!Number.isInteger(editingDuration.value) || editingDuration.value < 1) { store.notify('課程分鐘數必須為大於 0 的整數。', 'error'); return }
  if (editingClass.value.capacity < editingClass.value.booked_count) { store.notify('人數上限不可低於目前已預約人數。', 'error'); return }
  if (await store.updateClass(editingClass.value.id, { title: editingClass.value.title, instructor_id: editingClass.value.instructor_id, instructor_name: editingClass.value.instructor_name, instructor_bio: editingClass.value.instructor_bio, course_type: editingClass.value.course_type, room: editingClass.value.room, level: editingClass.value.level, description: editingClass.value.description, start_time: taiwanInputToIso(editingClass.value.start_time), end_time: endIsoAfterDuration(editingClass.value.start_time, editingDuration.value), capacity: editingClass.value.capacity })) editingClass.value = null
}
const periods = ref<Array<{ id: string; title: string; start_date: string | null; end_date: string | null; start_time: string | null; duration_minutes: number; course_type: string; room: string | null; capacity: number; level: string; description: string | null; instructor_id: string | null; instructor_name: string | null; instructor_bio: string | null }>>([])
const expandedPeriods = ref<Record<string, boolean>>({})
const taiwanToday = computed(() => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Taipei', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()).replace(/\//g, '-'))
const standaloneClasses = computed(() => store.classes.filter((item) => !item.period_id))
const periodGroups = computed(() => periods.value.map((period) => ({ period, classes: store.classes.filter((item) => item.period_id === period.id).sort((a, b) => a.start_time.localeCompare(b.start_time)) })).filter((group) => group.classes.length > 0))
const activePeriodGroups = computed(() => periodGroups.value.filter((group) => !group.period.end_date || group.period.end_date >= taiwanToday.value))
const expiredPeriodGroups = computed(() => periodGroups.value.filter((group) => Boolean(group.period.end_date) && group.period.end_date! < taiwanToday.value))
const activeStandaloneClasses = computed(() => standaloneClasses.value.filter((item) => new Date(item.end_time).getTime() >= Date.now()))
const expiredStandaloneClasses = computed(() => standaloneClasses.value.filter((item) => new Date(item.end_time).getTime() < Date.now()))
async function loadPeriods() {
  if (!supabase) return
  const { data, error } = await supabase.from('course_periods').select('*').order('start_date', { ascending: true })
  if (error) store.notify(`課程期別載入失敗：${error.message}`, 'error')
  else periods.value = (data ?? []) as typeof periods.value
}
async function editPeriod(event: Event, periodId: string) {
  const period = periods.value.find((item) => item.id === periodId)
  if (!period) return
  positionPopup(event)
  editingPeriodId.value = periodId
  classForm.value = {
    title: period.title,
    instructor_id: period.instructor_id ?? '',
    course_type: (period.course_type as CourseType) || '常態課',
    room: period.room ?? 'A 教室',
    start_time: period.start_time ?? '',
    duration_minutes: period.duration_minutes || 60,
    capacity: period.capacity || 12,
    level: (period.level as YogaClass['level']) || '初階',
    description: period.description ?? '',
    instructor_bio: period.instructor_bio ?? '',
    weekday: 1,
    start_date: period.start_date ?? '',
    end_date: period.end_date ?? '',
  }
  showClassForm.value = true
}
function togglePeriod(periodId: string) { expandedPeriods.value[periodId] = !expandedPeriods.value[periodId] }
function openNewPeriod(event: Event) {
  positionPopup(event)
  editingPeriodId.value = null
  classForm.value = { title: '', instructor_id: '', course_type: '常態課', room: 'A 教室', start_time: '', duration_minutes: 60, capacity: 12, level: '初階', description: '', instructor_bio: '', weekday: 1, start_date: '', end_date: '' }
  showClassForm.value = true
  void loadInstructors()
}
onMounted(async () => { await loadInstructors(); await store.loadSchedule(); await loadPeriods(); await loadStudents(); await loadClassParticipants() })
</script>

<template>
  <div class="animate-rise">
    <section class="mb-5 flex items-center justify-between rounded-3xl bg-ink p-5 text-white"><div><p class="mb-1 text-[11px] tracking-[.18em] text-white/60">STUDIO OVERVIEW</p><p class="font-display text-xl">今天，教室平安運轉。</p></div><Settings2 :size="22" class="text-[#d9c8a9]" /></section>
    <div class="mb-5 grid grid-cols-2 gap-1 rounded-2xl bg-sand p-1"><button class="rounded-xl py-2.5 text-xs" :class="activeTab === 'students' ? 'bg-white font-semibold text-sage shadow-sm' : 'text-stone-500'" @click="activeTab = 'students'"><UserRound :size="15" class="mr-1 inline" />學員管理</button><button class="rounded-xl py-2.5 text-xs" :class="activeTab === 'classes' ? 'bg-white font-semibold text-sage shadow-sm' : 'text-stone-500'" @click="activeTab = 'classes'"><CalendarPlus :size="15" class="mr-1 inline" />排課管理</button></div>
    <div class="mb-5 grid grid-cols-3 gap-2"><button class="rounded-xl border border-sand bg-white py-2.5 text-[11px] text-sage" @click="router.push('/admin/members')"><UserRound :size="14" class="mr-1 inline" />會員</button><button class="rounded-xl border border-sand bg-white py-2.5 text-[11px] text-sage" @click="router.push('/admin/orders')"><ReceiptText :size="14" class="mr-1 inline" />核帳</button><button class="rounded-xl border border-sand bg-white py-2.5 text-[11px] text-sage" @click="router.push('/admin/plans')">方案</button></div>
    <template v-if="activeTab === 'students'"><div class="relative mb-4"><Search :size="16" class="absolute left-3 top-3 text-stone-400" /><input v-model="search" placeholder="搜尋學員姓名或電話" class="w-full rounded-2xl border border-sand bg-white py-2.5 pl-9 pr-3 text-sm" /></div><div class="space-y-3"><article v-for="(student, index) in students.filter(item => !search || item.name.includes(search) || item.phone.includes(search))"     :key="student.id" class="rounded-3xl border border-sand bg-white p-4"><div class="flex items-center gap-3"><span class="grid h-10 w-10 place-items-center rounded-full bg-[#e3ece3] font-semibold text-sage">{{ student.name.slice(0, 1) }}</span><div class="flex-1"><p class="text-sm font-semibold">{{ student.name }}</p><p class="mt-1 text-[11px] text-stone-400">{{ student.phone }}</p></div><div class="text-right"><strong class="text-lg text-sage">{{ student.credits }}</strong><p class="text-[10px] text-stone-400">剩餘堂數</p></div></div><div class="mt-3 flex gap-2 border-t border-sand pt-3"><button class="flex-1 rounded-xl bg-[#eef3ee] py-2 text-xs font-semibold text-sage" @click="adjust(index, 1)"><Plus :size="14" class="mr-1 inline" />贈送一堂</button><button class="flex-1 rounded-xl bg-[#f8eeeb] py-2 text-xs font-semibold text-clay" @click="adjust(index, -1)"><Minus :size="14" class="mr-1 inline" />扣除一堂</button></div></article></div></template>
    <template v-else>
      <div class="mb-3 flex items-center justify-between">
        <h2 class="font-display text-xl">課程與期別</h2>
        <button class="rounded-xl bg-sage px-3 py-2 text-xs font-semibold text-white" @click="openNewPeriod($event)"><Plus :size="14" class="mr-1 inline" />新增課程</button>
      </div>
      <section class="mb-5">
        <div class="mb-3 flex items-center justify-between"><h3 class="font-semibold text-sage">有效課程與期別</h3><span class="text-[11px] text-stone-400">共 {{ activePeriodGroups.length + activeStandaloneClasses.length }} 項</span></div>
        <div class="space-y-3">
          <article v-for="group in activePeriodGroups" :key="group.period.id" class="overflow-hidden rounded-3xl border border-sand bg-white">
            <div class="flex cursor-pointer items-center gap-3 p-4" @click="togglePeriod(group.period.id)">
              <div class="grid h-10 w-10 place-items-center rounded-2xl bg-[#f4ede7] text-clay"><CalendarPlus :size="19" /></div>
              <div class="flex-1"><p class="text-sm font-semibold">{{ group.period.title }}</p><p class="mt-1 text-[11px] text-stone-500">課程期別 · {{ group.period.start_date || '未設定開始日' }} ～ {{ group.period.end_date || '未設定結束日' }} · 共 {{ group.classes.length }} 堂</p><p class="mt-1 text-[11px] text-stone-400">{{ group.period.instructor_name || '未指定老師' }} · {{ group.period.room || '未指定教室' }} · 名額 {{ group.period.capacity }}</p></div>
              <button class="rounded-xl border border-sand px-2.5 py-2 text-[11px] text-sage" @click.stop="editPeriod($event, group.period.id)">編輯期別</button>
              <button type="button" class="grid h-9 w-9 place-items-center rounded-xl text-stone-400" :aria-label="`展開${group.period.title}`" @click.stop="togglePeriod(group.period.id)"><ChevronRight :size="17" :class="{ 'rotate-90': expandedPeriods[group.period.id] }" /></button>
            </div>
            <div v-if="expandedPeriods[group.period.id]" class="border-t border-sand bg-[#fcfbf8] p-3"><p class="mb-2 text-xs font-semibold text-stone-600">展開課堂（各日期）</p><button v-for="item in group.classes" :key="item.id" type="button" class="mb-2 flex w-full items-center justify-between rounded-2xl border border-sand bg-white p-3 text-left" @click.stop="editClass($event, item)"><div><p class="text-sm font-semibold">{{ formatTaiwanDateTime(item.start_time) }} ～ {{ formatTaiwanTime(item.end_time) }}</p><p class="mt-1 text-[11px] text-stone-400">預約 {{ item.booked_count }} / {{ item.capacity }} 人 · {{ item.room }} · {{ durationForClass(item) }} 分鐘</p></div><ChevronRight :size="16" class="text-stone-300" /></button></div>
          </article>
          <article v-for="item in activeStandaloneClasses" :key="item.id" class="rounded-3xl border border-sand bg-white p-4" @click="editClass($event, item)"><div class="flex items-center gap-3"><div class="grid h-10 w-10 place-items-center rounded-2xl bg-[#f4ede7] text-clay"><CalendarPlus :size="19" /></div><div class="flex-1"><p class="text-sm font-semibold">{{ item.title }}</p><p class="mt-1 text-[11px] text-stone-500">{{ formatTaiwanDateTime(item.start_time) }} ～ {{ formatTaiwanDateTime(item.end_time) }} · {{ durationForClass(item) }} 分鐘</p><p class="mt-1 text-[11px] text-stone-400">{{ item.instructor_name || '未指定老師' }} · 預約 {{ item.booked_count }} / {{ item.capacity }} 人</p></div><ChevronRight :size="17" class="text-stone-300" /></div></article>
        </div>
      </section>
      <section v-if="expiredPeriodGroups.length || expiredStandaloneClasses.length">
        <div class="mb-3 flex items-center justify-between"><h3 class="font-semibold text-stone-500">已過期課程與期別</h3><span class="text-[11px] text-stone-400">共 {{ expiredPeriodGroups.length + expiredStandaloneClasses.length }} 項</span></div>
        <div class="space-y-3">
          <article v-for="group in expiredPeriodGroups" :key="group.period.id" class="overflow-hidden rounded-3xl border border-dashed border-stone-300 bg-stone-50">
            <div class="flex cursor-pointer items-center gap-3 p-4" @click="togglePeriod(group.period.id)"><div class="grid h-10 w-10 place-items-center rounded-2xl bg-stone-200 text-stone-500"><CalendarPlus :size="19" /></div><div class="flex-1"><p class="text-sm font-semibold text-stone-600">{{ group.period.title }}</p><p class="mt-1 text-[11px] text-stone-400">課程期別已過期 · {{ group.period.end_date }} · 共 {{ group.classes.length }} 堂</p></div><button class="rounded-xl border border-stone-300 px-2.5 py-2 text-[11px] text-stone-500" @click.stop="editPeriod($event, group.period.id)">查看／編輯</button></div>
          </article>
          <article v-for="item in expiredStandaloneClasses" :key="item.id" class="rounded-3xl border border-dashed border-stone-300 bg-stone-50 p-4"><div class="flex items-center gap-3"><div class="grid h-10 w-10 place-items-center rounded-2xl bg-stone-200 text-stone-500"><CalendarPlus :size="19" /></div><div class="flex-1"><p class="text-sm font-semibold text-stone-600">{{ item.title }}</p><p class="mt-1 text-[11px] text-stone-400">已過期 · {{ formatTaiwanDateTime(item.end_time) }}</p></div></div></article>
        </div>
      </section>
    </template>

    <div v-if="showClassForm" class="fixed inset-0 z-[100]" @click.self="showClassForm = false; editingPeriodId = null">
      <section :style="popupStyle" class="fixed overflow-y-auto rounded-[28px] bg-cream p-5 pb-8 shadow-xl sm:p-6"><h2 class="sticky top-[-20px] z-10 mb-4 -mx-5 flex items-center bg-cream px-5 py-3 font-display text-xl sm:-mx-6 sm:px-6">{{ editingPeriodId ? '編輯課程期別' : '新增週期課程' }}</h2><div class="space-y-3"><input v-model="classForm.title" placeholder="課程名稱" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /><select v-model="classForm.instructor_id" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"><option value="">選擇授課老師</option><option v-for="teacher in instructors" :key="teacher.id" :value="teacher.id">{{ teacher.full_name }}{{ teacher.email ? ` · ${teacher.email}` : '' }}</option></select><select v-model="classForm.course_type" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"><option>常態課</option><option>預約團體課</option><option>一對一私人課</option><option>單堂工作坊</option></select><select v-model.number="classForm.weekday" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"><option v-for="(day, index) in ['星期日','星期一','星期二','星期三','星期四','星期五','星期六']" :key="day" :value="index">{{ day }}</option></select><div class="grid grid-cols-2 gap-2"><label class="text-[11px] text-stone-500">開始日期<input v-model="classForm.start_date" type="date" class="mt-1 w-full rounded-xl border border-sand bg-white px-2 py-2.5 text-xs" /></label><label class="text-[11px] text-stone-500">結束日期<input v-model="classForm.end_date" type="date" class="mt-1 w-full rounded-xl border border-sand bg-white px-2 py-2.5 text-xs" /></label></div><div class="grid grid-cols-2 gap-2"><label class="text-[11px] text-stone-500">開始時間<input v-model="classForm.start_time" type="time" step="60" class="mt-1 w-full rounded-xl border border-sand bg-white px-2 py-2.5 text-xs" /></label><label class="text-[11px] text-stone-500">課程長度（分鐘）<input v-model.number="classForm.duration_minutes" type="number" min="1" step="1" placeholder="60 / 75 / 120" class="mt-1 w-full rounded-xl border border-sand bg-white px-2 py-2.5 text-xs" /></label></div><div class="rounded-2xl border border-sand bg-white p-3"><p class="mb-2 text-xs font-semibold text-stone-600">整期課提前結束（選填原因）</p><input v-model="periodCancellationReason" placeholder="例如：老師出差、場地維修" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /><p class="mt-2 text-[11px] leading-relaxed text-stone-500">將結束日期設為上方「結束日期」。此日期後的課堂會標記停課，已報名學員與候補會取消並退回可退堂數。</p></div><p v-if="classForm.start_time && recurringEndTime" class="rounded-xl bg-white px-3 py-2 text-xs text-stone-500">預計時間：{{ classForm.start_time }} 〜 {{ recurringEndTime }}（{{ classForm.duration_minutes }} 分鐘）</p><div class="grid grid-cols-2 gap-2"><input v-model.number="classForm.capacity" type="number" min="1" placeholder="名額" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /><input v-model="classForm.room" placeholder="教室" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /></div><select v-model="classForm.level" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"><option>初階</option><option>中階</option><option>高階</option></select><input v-model="classForm.instructor_bio" placeholder="老師介紹（選填）" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /><textarea v-model="classForm.description" placeholder="課程說明" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"></textarea></div><div class="mt-5 flex gap-2"><button class="flex-1 rounded-xl border border-sand py-3 text-sm" @click="showClassForm = false; editingPeriodId = null">取消</button><button class="flex-1 rounded-xl bg-sage py-3 text-sm font-semibold text-white" @click="addClass">{{ editingPeriodId ? '儲存期別修改' : '儲存課程' }}</button></div></section>
    </div>
    <div v-if="editingClass" class="fixed inset-0 z-[100]" @click.self="editingClass = null"><section :style="popupStyle" class="fixed overflow-y-auto rounded-[28px] bg-cream p-5 shadow-xl sm:p-6"><div class="sticky top-[-20px] z-10 -mx-5 mb-4 flex items-center justify-between bg-cream px-5 py-3 sm:-mx-6 sm:px-6"><h2 class="font-display text-xl">修改單堂課程</h2><button @click="editingClass = null"><X :size="18" /></button></div><div class="space-y-3"><input v-model="editingClass.title" placeholder="課程名稱" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /><select v-model="editingClass.instructor_id" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"><option v-for="teacher in instructors" :key="teacher.id" :value="teacher.id">{{ teacher.full_name }}</option></select><select v-model="editingClass.course_type" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"><option>常態課</option><option>預約團體課</option><option>一對一私人課</option><option>單堂工作坊</option></select><label class="block text-xs text-stone-500">上課開始時間<input v-model="editingClass.start_time" type="datetime-local" step="60" class="mt-1 w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /></label><label class="block text-xs text-stone-500">課程長度（分鐘）<input v-model.number="editingDuration" type="number" min="1" step="1" class="mt-1 w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /></label><p class="rounded-xl bg-white px-3 py-2 text-xs text-stone-500">結束時間會依開始時間與 {{ editingDuration }} 分鐘自動計算</p><div class="rounded-2xl border border-[#e5c3bd] bg-[#fff8f6] p-3"><p class="mb-2 text-xs font-semibold text-[#a85b52]">停課此單堂課程</p><input v-model="classCancellationReason" placeholder="停課原因（選填）" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /><button class="mt-2 w-full rounded-xl bg-[#a85b52] py-2.5 text-xs font-semibold text-white" @click="stopClass">停課並取消已報名／候補</button></div><div class="grid grid-cols-2 gap-2"><label class="text-xs text-stone-500">人數上限<input v-model.number="editingClass.capacity" type="number" min="1" class="mt-1 w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /></label><label class="text-xs text-stone-500">教室<input v-model="editingClass.room" class="mt-1 w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /></label></div><select v-model="editingClass.level" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"><option>初階</option><option>中階</option><option>高階</option></select><input v-model="editingClass.instructor_bio" placeholder="老師介紹" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm" /><textarea v-model="editingClass.description" placeholder="課程說明" class="w-full rounded-xl border border-sand bg-white px-3 py-2.5 text-sm"></textarea></div><div class="mt-5 flex gap-2"><button class="flex-1 rounded-xl border border-sand py-3 text-sm" @click="editingClass = null">取消</button><button class="flex-1 rounded-xl bg-sage py-3 text-sm font-semibold text-white" @click="saveClass">儲存修改</button></div></section></div>
    <div v-if="store.toast" class="fixed left-1/2 top-5 z-[120] w-[calc(100%-2rem)] max-w-[398px] -translate-x-1/2 rounded-2xl bg-ink px-4 py-3 text-sm text-white shadow-lg">{{ store.toast.message }}</div>
  </div>
</template>
