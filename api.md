# API сервиса железнодорожных билетов

Справочник контрактов для семи сервисов варианта 9993. Владение данными и обоснование границ приведены в [каталоге](services.md). В таблицах HTTP путь указан относительно сервиса-владельца. Тела запросов и ответов используют JSON. Даты и время событий содержат смещение часового пояса.

Для методов личного кабинета отсутствие аутентификации даёт `401 Unauthorized`. Для ресурсов пользователя `404 Not Found` означает, что объект отсутствует или недоступен. `202 Accepted` подтверждает приём операции в обработку. Команды и события брокера используют бизнес-результаты; HTTP-коды относятся только к HTTP-вызовам.

## Booking and Ticketing

| Метод | Вход | Успех | Другие исходы |
|---|---|---|---|
| `POST /bookings` | `tripId`, `carriageId`, `seatId`, `fromStopId`, `toStopId` | `201` — `bookingId`, `expiresAt`, `amountMinor`, `currency`. Место и цена закреплены на выбранном участке. | `409` — хотя бы один перегон занят. |
| `PUT /bookings/{bookingId}/passenger` | `passengerId` | `204`, без тела. Повтор сохраняет прежний выбор. | `404` — Booking недоступна; `409` — истёк срок или началась оплата; `422` — профиль недоступен. |
| `POST /bookings/{bookingId}/payment` | Без тела | `202` — `paymentAttemptId`, статус, `expiresAt`; для завершённой попытки `200` с результатом. | `404`; `409` — новая оплата невозможна, например Passenger ещё не выбран. |
| `GET /bookings/{bookingId}` | `bookingId` в пути | `200` — `amountMinor`, `currency`, `paymentStatus` и `ticketId`. До выпуска Ticket его идентификатор равен `null`. | `404`. |
| `POST /tickets/{ticketId}/return` | Без тела | `202` — `ticketStatus`, `refundId`, `refundStatus`; повтор для оформленного возврата — `200` с тем же `refundId`. | `404`; `409` — условия возврата не выполнены. |
| `POST /tickets/{ticketId}/resend-email` | Заголовок `Idempotency-Key` | `202` — `requestId`. Сетевой повтор использует тот же ключ; новое нажатие — новый. | `404`. |
| `GET /tickets` | Необязательный фильтр `period=upcoming` или `period=past` по времени отправления со станции посадки | `200` — массив `tickets` владельца Booking, включая аннулированные. В сводке: `ticketId`, `tripId`, остановки, `departureAt`, `ticketStatus`. | `401`; `400` — неизвестное значение фильтра. |
| `GET /tickets/{ticketId}` | Идентификатор Ticket | `200` — сводка, Carriage, Seat и снимок Passenger; после запроса возврата — `refundId` и `refundStatus`. | `401`; `404` — Ticket отсутствует или недоступен. |

После запуска оплаты кабинет читает Booking через GET. Значения `paymentStatus`: `NOT_STARTED`, `PENDING`, `SUCCEEDED`, `FAILED`. При `SUCCEEDED` и пустом `ticketId` выпуск ещё выполняется.

**Служебное HTTP API.** Для запросов требуется идентификация вызывающего сервиса. Проверка доступа выполняется в контексте пользователя, открывшего историю.

| Метод | Кто вызывает | Результат |
|---|---|---|
| `GET /internal/tickets/{ticketId}/email-copy` | Notifications | `200` — адрес доставки и копия выпущенного Ticket; `404` — Ticket отсутствует. |
| `GET /internal/tickets/{ticketId}/access` | Operation History | `204` — чтение разрешено; `404` — Ticket отсутствует или недоступен пользователю. При недоступности проверки Operation History отвечает клиенту `503`. |

**Исходящие сообщения.** Для Search сервис публикует начальный снимок доступности по `tripId` и события `SeatAvailabilityChanged` с ключом места, версией и занятыми перегонами. Для Payments посылает `RequestPayment` и `RequestRefund`. Событие `TicketIssued` получают Notifications и Operation History, команду `ResendTicketEmail` — Notifications, событие `TicketCancelled` — Operation History.

## Timetable

| Метод | Вход | Успех | Другие исходы |
|---|---|---|---|
| `POST /trips/{tripId}/publish` | Подготовленный Trip, запрос от сотрудника расписания | `200` — `tripId`, статус `PUBLISHED`. Повтор возвращает прежний результат. | `409` — данных для публикации недостаточно. |

Публикация порождает `TripSchedulePublished` для Search (рейс, остановки, времена движения) и `TripSeatLayoutPublished` для Booking and Ticketing (рейс, остановки, перегоны, состав и места). Каждое сообщение имеет собственный стабильный `eventId`.

## Search

`GET /trips?fromStationId=A&toStationId=C&departureDate=2026-12-10`. Все три параметра обязательны. Дата задаётся по местному времени станции посадки.

| Код | Ответ |
|---|---|
| `200 OK` | Массив `trips`. Элемент содержит `tripId`, `fromStopId`, `toStopId`, `departureAt`, `arrivalAt`, `availableSeatCount`. |
| `400 Bad Request` | Пропущен обязательный параметр или некорректна дата. |

Пустой массив означает отсутствие подходящих рейсов. У найденного рейса `availableSeatCount: 0` означает отсутствие места на всём участке, а `null` — ожидание данных. Источники индекса — сообщения от Timetable и Booking and Ticketing.

**Выбор конкретного места.** `GET /trips/{tripId}/seats?fromStopId=stop-2&toStopId=stop-5` возвращает `200`, например `{"seats":[{"carriageId":"c-1","seatId":"12"}]}`. Пустой массив означает отсутствие мест на всём участке. Коды ошибок: `400` — некорректные или пропущенные остановки, `404` — неизвестный Trip, `503` — ожидается снимок доступности. Выбранные идентификаторы используются в `POST /bookings`; окончательная проверка может вернуть `409`.

## Payments


Booking and Ticketing передаёт команды через брокер. Суммы задаются целым числом в минимальных единицах валюты.

| Команда | Поля | Результат |
|---|---|---|
| `RequestPayment` | `paymentAttemptId`, `bookingId`, `amountMinor`, `currency`, `expiresAt` | `PaymentSucceeded` или `PaymentFailed` для Booking and Ticketing. Просроченная до первой отправки попытка даёт `PaymentFailed` с причиной `PAYMENT_WINDOW_EXPIRED`. При неизвестном результате отправленной попытки после срока выполняется только сверка. События содержат идентификаторы попытки, Booking и Payment. |
| `RequestRefund` | `refundId`, `ticketId`, `paymentId`, `amountMinor`, `currency` | `RefundCompleted` или `RefundFailed` для Booking and Ticketing с идентификаторами Refund, Payment и Ticket. `RefundCompleted` также получает Operation History. |

Повтор с тем же идентификатором и данными относится к существующей операции. Несовпадение данных фиксируется как ошибка. При тайм-ауте провайдера операция остаётся `PENDING` до сверки. Личный кабинет получает результат через Booking and Ticketing.

## Passenger Management

| Метод | Вход | Успех | Другие исходы |
|---|---|---|---|
| `POST /passengers` | `firstName`, `lastName`, `document` с `type` и `number` | `201` — `passengerId` и заголовок `Location`. Владелец определяется по сессии. | `422` — данные профиля некорректны. |
| `GET /passengers` | Текущая сессия | `200` — массив доступных профилей с идентификатором, именем и фамилией; возможен пустой массив. | `401`. |
| `GET /passengers/{passengerId}` | Идентификатор профиля | `200` — профиль и заголовок `ETag`. | `404`. |
| `PATCH /passengers/{passengerId}` | Изменённые поля, заголовок `If-Match` с прочитанным ETag | `200` — обновлённый профиль и новый `ETag`. | `404`; `412` — версия устарела; `422` — данные некорректны; `428` — отсутствует `If-Match`. |

Для выбора Passenger и выпуска Ticket сервис Booking and Ticketing читает профиль от своего служебного имени с проверкой доступа владельца Booking.

## Notifications

| Вход от Booking and Ticketing | Поля для обработки | Результат |
|---|---|---|
| `TicketIssued` | `eventId`, `ticketId` | Одно задание EmailDelivery для автоматической отправки по этому событию. |
| `ResendTicketEmail` | `requestId`, `ticketId` | Отдельное задание для каждого нового запроса пассажира. Повтор того же запроса находит существующее задание. |

Адрес и копия Ticket запрашиваются через служебное API Booking and Ticketing. Принятие письма провайдером даёт статус `ACCEPTED`, подтверждение доставки — `DELIVERED`, окончательный отказ — `FAILED`. Кнопка личного кабинета вызывает `POST /tickets/{ticketId}/resend-email` в Booking and Ticketing.

## Operation History

`GET /tickets/{ticketId}/history`. Перед чтением сервис запрашивает у Booking and Ticketing право доступа к Ticket.

| Код | Ответ |
|---|---|
| `200 OK` | `ticketId` и массив `events` в порядке времени операции. Элемент содержит `type` и `occurredAt`. До доставки событий массив может быть пустым. |
| `401 Unauthorized` | Требуется вход в кабинет. |
| `404 Not Found` | Ticket отсутствует или недоступен. |
| `503 Service Unavailable` | Право доступа временно невозможно проверить. |

Источники истории — `TicketIssued`, `TicketCancelled` и `RefundCompleted`. Записи связываются по `ticketId`. Повтор определяется по паре «источник, eventId».
