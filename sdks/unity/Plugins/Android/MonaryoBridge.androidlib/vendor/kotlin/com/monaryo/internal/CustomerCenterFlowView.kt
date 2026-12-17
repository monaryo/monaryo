package com.monaryo.internal

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** İptal ve iade akışının adımları: neden anketi ve teklif. "Devam et" düğmesi her adımda aynı yerde ve görünürdür. */
@Composable
internal fun CustomerCenterFlowContent(
    session: CustomerCenterFlowSession,
    strings: CustomerCenterStrings,
    busy: Boolean,
    onAnswer: (reasonId: String, comment: String?) -> Unit,
    onAccept: () -> Unit,
    onContinue: () -> Unit,
    onBack: () -> Unit,
) {
    val kind = session.kind.value
    Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        when (val step = session.step) {
            is CustomerCenterFlowSession.Step.Survey -> {
                Heading(session.flow.title ?: strings["flow.$kind.title"])
                Survey(session, strings, busy, onAnswer)
            }
            is CustomerCenterFlowSession.Step.Offer -> OfferStep(step.offer, strings, busy, onAccept)
            is CustomerCenterFlowSession.Step.Store -> Unit
        }
        TextButton(onClick = onContinue, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text(strings["flow.$kind.continue"])
        }
        TextButton(onClick = onBack, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text(strings["flow.back"], color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun Survey(
    session: CustomerCenterFlowSession,
    strings: CustomerCenterStrings,
    busy: Boolean,
    onAnswer: (String, String?) -> Unit,
) {
    var selected by rememberSaveable(session.sessionId) { mutableStateOf<String?>(null) }
    var comment by rememberSaveable(session.sessionId) { mutableStateOf("") }
    for (reason in session.flow.reasons) {
        val isSelected = selected == reason.id
        Surface(
            shape = RoundedCornerShape(12.dp),
            border = BorderStroke(1.dp, if (isSelected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant),
            modifier = Modifier
                .fillMaxWidth()
                .selectable(selected = isSelected, enabled = !busy, role = Role.RadioButton) {
                    if (reason.freeText) selected = reason.id else onAnswer(reason.id, null)
                },
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 12.dp)) {
                Text(reason.title ?: strings["reason.${session.kind.value}.${reason.id}"], style = MaterialTheme.typography.bodyLarge)
            }
        }
        if (isSelected) {
            OutlinedTextField(
                value = comment,
                onValueChange = { comment = it },
                label = { Text(strings["flow.comment"]) },
                enabled = !busy,
                minLines = 3,
                modifier = Modifier.fillMaxWidth(),
            )
            Button(onClick = { onAnswer(reason.id, comment) }, enabled = !busy, modifier = Modifier.heightIn(min = 48.dp)) {
                Text(strings["flow.next"])
            }
        }
    }
}

@Composable
private fun OfferStep(offer: CustomerCenterConfig.Offer, strings: CustomerCenterStrings, busy: Boolean, onAccept: () -> Unit) {
    Heading(offer.title ?: strings["offer.${offer.type}.title"])
    Text(
        offer.message ?: strings["offer.${offer.type}.message"],
        style = MaterialTheme.typography.bodyLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    if (offer.type == "message") return
    Button(onClick = onAccept, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
        if (busy) {
            CircularProgressIndicator(
                strokeWidth = 2.dp,
                modifier = Modifier.size(20.dp).semantics { contentDescription = strings["loading"] },
            )
        } else {
            Text(offer.buttonTitle ?: strings["offer.${offer.type}.button"])
        }
    }
}

@Composable
private fun Heading(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.titleLarge,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier.semantics { heading() },
    )
}
